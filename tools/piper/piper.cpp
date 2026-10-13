#include <iostream>
#include <map>
#include <optional>
#include <string>

#include "slang.h"
#include "slang-com-ptr.h"
#include "slang-com-helper.h"
#include "json.hpp"

using namespace slang;
using json = nlohmann::json;
using Slang::ComPtr;

// A uniform field and its (std140) byte offset in its buffer.
struct Field
{
    std::string name;
    std::string type;
    int offset;
};

// The contents of a uniform buffer.
struct Layout
{
    int size;
    std::vector<Field> fields;
};

// A uniform buffer bound to a pass.
struct Buffer : Layout
{
    int binding;
};

struct VertexAttribute
{
    std::string name;
    std::string semantic;
    int location;
    std::string type;
};

// A framebuffer (schema) bound to a pass: each target's texture binding when
// read, its output location when written.
struct FramebufferBinding
{
    std::string framebuffer;
    std::map<std::string, int> targets;
};

struct ConcretePass
{
    std::string name;
    std::optional<std::string> material; // the pass's Material capability, if it has one
    std::string vertProgram;
    std::string fragProgram;

    std::vector<VertexAttribute> vertexInputs;
    std::map<std::string, FramebufferBinding> reads; // slot (pass field) -> framebuffer
    FramebufferBinding write;
    std::map<std::string, Buffer> capabilities; // "self" or capability buffer field -> buffer
    json options;                               // attributes: {name: {field: value}}
};

struct Framebuffer
{
    std::map<std::string, std::string> targets; // target -> format
    json options;
};

NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(Field, name, type, offset)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(Layout, size, fields)
NLOHMANN_DEFINE_DERIVED_TYPE_NON_INTRUSIVE(Buffer, Layout, binding)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(VertexAttribute, name, semantic, location, type)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(FramebufferBinding, framebuffer, targets)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(ConcretePass, name, material, vertProgram, fragProgram, vertexInputs, reads, write, capabilities, options)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(Framebuffer, targets, options)

static std::string fullName(TypeReflection *t)
{
    ComPtr<IBlob> blob;
    t->getFullName(blob.writeRef());
    return (const char *)blob->getBufferPointer();
}

// "GBuffer<Read>" -> "GBuffer", "GBufferPass<CheckerMaterial>" -> "GBufferPass"
static std::string baseName(const std::string &s)
{
    return s.substr(0, s.find('<'));
}

using Path = std::vector<VariableLayoutReflection *>;

// Calls visit(path, offset) for every leaf under `var`. Slang reports each
// offset relative to its parent, so `offset` is the cumulative one in
// `category`, summed along the path.
template <class F>
static void walk(VariableLayoutReflection *var, ParameterCategory category, size_t offset, Path &path, F &&visit)
{
    offset += var->getOffset(category);
    path.push_back(var);
    TypeLayoutReflection *type = var->getTypeLayout();
    auto kind = type->getKind();
    if (kind == TypeReflection::Kind::ConstantBuffer || kind == TypeReflection::Kind::ParameterBlock)
        walk(type->getElementVarLayout(), category, offset, path, visit);
    else if (type->getFieldCount() == 0)
        visit(path, offset);
    else
        for (int i = 0; i < type->getFieldCount(); i++)
            walk(type->getFieldByIndex(i), category, offset, path, visit);
    path.pop_back();
}

// Index of the target (an ITarget<Read> or ITarget<Write>) the leaf at the end
// of `path` belongs to, or -1. The variable before it holds the target, i.e.
// is the framebuffer.
static int targetIndex(const Path &path, ProgramLayout *layout)
{
    TypeReflection *read = layout->findTypeByName("ITarget<Read>");
    TypeReflection *write = layout->findTypeByName("ITarget<Write>");
    for (int i = int(path.size()) - 1; i > 0; i--)
    {
        TypeReflection *t = path[i]->getTypeLayout()->getType();
        if (layout->isSubType(t, read) || layout->isSubType(t, write))
            return i;
    }
    return -1;
}

// The plain-data fields of a struct and their offsets; resource and buffer
// fields take no uniform space and are left out.
static Layout uniformLayout(TypeLayoutReflection *type)
{
    const auto uniform = ParameterCategory::Uniform;
    Layout l{int(type->getSize(uniform)), {}};
    for (int i = 0; i < type->getFieldCount(); i++)
    {
        VariableLayoutReflection *f = type->getFieldByIndex(i);
        if (f->getTypeLayout()->getSize(uniform) > 0)
            l.fields.push_back({f->getName(), fullName(f->getTypeLayout()->getType()), int(f->getOffset(uniform))});
    }
    return l;
}

// The vertex attributes the (linked) vertex stage reads: every varying input
// with a semantic, at its location.
static void reflectVertex(ProgramLayout *layout, ConcretePass &out)
{
    EntryPointReflection *vert = layout->getEntryPointByIndex(0);
    Path path;
    for (int i = 0; i < vert->getParameterCount(); i++)
        walk(vert->getParameterByIndex(i), ParameterCategory::VaryingInput, 0, path, [&](const Path &p, size_t location)
        {
            if (const char *semantic = p.back()->getSemanticName())
                out.vertexInputs.push_back({p.back()->getName(), semantic, int(location),
                                            fullName(p.back()->getTypeLayout()->getType())});
        });
}

// Fills the pass's framebuffer reads and writes and its buffers from the
// (linked) fragment stage: the targets in its parameters are read (texture
// bindings), the targets in its result are written (output locations).
static void reflectFragment(ProgramLayout *layout, ConcretePass &out)
{
    EntryPointReflection *frag = layout->getEntryPointByIndex(0);
    Path path;
    // The variable holding a target is the framebuffer: a slot when read.
    auto bind = [](FramebufferBinding &fb, const Path &p, int t, size_t index)
    {
        fb.framebuffer = baseName(fullName(p[t - 1]->getTypeLayout()->getType()));
        fb.targets[p[t]->getName()] = int(index);
    };
    const auto slot = ParameterCategory::DescriptorTableSlot;
    for (int i = 0; i < frag->getParameterCount(); i++)
    {
        VariableLayoutReflection *param = frag->getParameterByIndex(i);
        walk(param, slot, 0, path, [&](const Path &p, size_t index)
        {
            int t = targetIndex(p, layout);
            if (t > 0)
                bind(out.reads[p[t - 1]->getName()], p, t, index);
        });

        // Capabilities are buffer fields of the pass (the one ConstantBuffer
        // parameter); Slang gives each its own binding.
        if (param->getTypeLayout()->getKind() != TypeReflection::Kind::ConstantBuffer)
            continue;
        VariableLayoutReflection *elem = param->getTypeLayout()->getElementVarLayout();
        // "self": the pass's own uniform block, which only exists if it has plain data
        if (elem->getTypeLayout()->getSize(ParameterCategory::Uniform) > 0)
            out.capabilities["self"] = {uniformLayout(elem->getTypeLayout()),
                                        int(param->getOffset(slot) +
                                            param->getTypeLayout()->getContainerVarLayout()->getOffset(slot))};
        for (int j = 0; j < elem->getTypeLayout()->getFieldCount(); j++)
        {
            VariableLayoutReflection *f = elem->getTypeLayout()->getFieldByIndex(j);
            if (f->getTypeLayout()->getKind() == TypeReflection::Kind::ConstantBuffer)
                out.capabilities[f->getName()] = {uniformLayout(f->getTypeLayout()->getElementTypeLayout()),
                                                  int(param->getOffset(slot) + elem->getOffset(slot) + f->getOffset(slot))};
        }
    }
    walk(frag->getResultVarLayout(), ParameterCategory::VaryingOutput, 0, path, [&](const Path &p, size_t index)
    {
        int t = targetIndex(p, layout);
        if (t > 0)
            bind(out.write, p, t, index);
    });
}

using Enums = std::map<std::string, std::vector<std::string>>; // enum -> case names

// A type's attributes as {name: {field: value}}. Each attribute is a struct
// named <name>Attribute whose fields give the argument names and types.
static json options(TypeReflection *t, ProgramLayout *layout, const Enums &enums)
{
    json out = json::object();
    for (int i = 0; i < t->getUserAttributeCount(); i++)
    {
        UserAttribute *a = t->getUserAttributeByIndex(i);
        TypeReflection *def = layout->findTypeByName((std::string(a->getName()) + "Attribute").c_str());
        json args = json::object();
        for (int j = 0; j < a->getArgumentCount(); j++)
        {
            VariableReflection *field = def->getFieldByIndex(j);
            std::string type = fullName(field->getType());
            int value = 0;
            a->getArgumentValueInt(j, &value);
            if (enums.count(type))
                args[field->getName()] = enums.at(type).at(value);
            else if (type == "bool")
                args[field->getName()] = value != 0;
            else
                args[field->getName()] = value;
        }
        out[a->getName()] = args;
    }
    return out;
}

// Enum case names, in declaration order, for every enum in `module`.
static void collectEnums(IModule *module, Enums &enums)
{
    DeclReflection *decls = module->getModuleReflection();
    for (int i = 0; i < decls->getChildrenCount(); i++)
    {
        DeclReflection *e = decls->getChild(i);
        if (e->getKind() != DeclReflection::Kind::Enum)
            continue;
        auto &cases = enums[e->getName()];
        for (int j = 0; j < e->getChildrenCount(); j++)
        {
            const char *name = e->getChild(j)->getName();
            if (name && name[0] != '$') // skip synthesized members
                cases.push_back(name);
        }
    }
}

// Compiles a pass type through the engine's vert<P>/frag<P> entry points.
struct Compiler
{
    ISession *session;
    IModule *module;
    ComPtr<IEntryPoint> vert, frag;

    // Specializes one stage with the pass and links it on its own, so both
    // stages number their bindings from 0. Null if the pass doesn't specialize.
    ComPtr<IComponentType> link(IEntryPoint *entry, TypeReflection *pass)
    {
        SpecializationArg arg = SpecializationArg::fromType(pass);
        ComPtr<IComponentType> specialized, composite, linked;
        if (SLANG_FAILED(entry->specialize(&arg, 1, specialized.writeRef())))
            return nullptr;
        IComponentType *parts[] = {module, specialized};
        if (SLANG_FAILED(session->createCompositeComponentType(parts, 2, composite.writeRef())) ||
            SLANG_FAILED(composite->link(linked.writeRef())))
            return nullptr;
        return linked;
    }

    // The stage's GLSL, or empty (with diagnostics printed) on failure.
    static std::string code(IComponentType *linked)
    {
        ComPtr<IBlob> code, diag;
        if (SLANG_SUCCEEDED(linked->getEntryPointCode(0, 0, code.writeRef(), diag.writeRef())))
            return (const char *)code->getBufferPointer();
        if (diag)
            std::cerr << (const char *)diag->getBufferPointer();
        return "";
    }

    bool compile(TypeReflection *pass, ConcretePass &out)
    {
        ComPtr<IComponentType> vertLinked = link(vert, pass), fragLinked = link(frag, pass);
        if (!vertLinked || !fragLinked)
            return false;
        out.vertProgram = code(vertLinked);
        out.fragProgram = code(fragLinked);
        if (out.vertProgram.empty() || out.fragProgram.empty())
            return false;
        reflectVertex(vertLinked->getLayout(), out);
        reflectFragment(fragLinked->getLayout(), out);
        return true;
    }
};

int main(int argc, char *argv[])
{
    if (argc < 2)
    {
        std::cerr << "Please specify the shaders directory!\n";
        return 1;
    }

    std::string engineSearchPath = std::string(argv[1]);
    engineSearchPath += "/engine";

    const char *searchPaths[] = {argv[1], engineSearchPath.c_str()};

    ComPtr<IGlobalSession> globalSession;
    createGlobalSession(globalSession.writeRef());

    SessionDesc sessionDesc;
    {
        TargetDesc targetDesc;
        {
            targetDesc.format = SLANG_GLSL;
            targetDesc.profile = globalSession->findProfile("glsl_460");
        }

        sessionDesc.targets = &targetDesc;
        sessionDesc.targetCount = 1;

        sessionDesc.searchPaths = searchPaths;
        sessionDesc.searchPathCount = 2;
    }

    ComPtr<ISession> session;
    globalSession->createSession(sessionDesc, session.writeRef());

    ////

    ComPtr<IBlob> diag;
    IModule *engineModule = session->loadModule("engine", diag.writeRef());
    IModule *demoModule = engineModule ? session->loadModule("demo", diag.writeRef()) : nullptr;
    if (!demoModule)
    {
        std::cerr << (diag ? (const char *)diag->getBufferPointer() : "failed to load the shader modules\n");
        return 1;
    }

    Compiler compiler{session, demoModule};
    engineModule->findEntryPointByName("vert", compiler.vert.writeRef());
    engineModule->findEntryPointByName("frag", compiler.frag.writeRef());

    ProgramLayout *layout = demoModule->getLayout();
    TypeReflection *iRenderPass = layout->findTypeByName("IRenderPass");
    TypeReflection *iAcceptsMaterial = layout->findTypeByName("IAcceptsMaterial");
    Enums enums;
    collectEnums(engineModule, enums);

    std::vector<std::string> structNames, genericNames;
    DeclReflection *decls = demoModule->getModuleReflection();
    for (int i = 0; i < decls->getChildrenCount(); i++)
    {
        DeclReflection *d = decls->getChild(i);
        if (!d->getName())
            continue; // e.g. generic extensions
        if (d->getKind() == DeclReflection::Kind::Generic)
            genericNames.push_back(d->getName());
        else if (d->getKind() == DeclReflection::Kind::Struct)
            structNames.push_back(d->getName());
    }
    // Candidate types: every struct, and every generic applied to every struct.
    // findTypeByName returns null when the generic's constraints aren't met,
    // so whatever resolves and is an IRenderPass is a program.
    std::vector<std::string> typeNames = structNames;
    for (auto &generic : genericNames)
        for (auto &arg : structNames)
            typeNames.push_back(generic + "<" + arg + ">");

    std::vector<ConcretePass> passes;
    std::map<std::string, Layout> materials;
    for (auto &typeName : typeNames)
    {
        TypeReflection *t = layout->findTypeByName(typeName.c_str());
        if (!t || !layout->isSubType(t, iRenderPass))
            continue;

        ConcretePass p;
        p.name = baseName(typeName);
        TypeReflection *material = layout->isSubType(t, iAcceptsMaterial)
                                       ? layout->findTypeByName((typeName + ".Material").c_str())
                                       : nullptr;
        if (material)
            p.material = fullName(material);
        p.options = options(t, layout, enums);
        if (!compiler.compile(t, p))
            continue;
        passes.push_back(p);

        // A material's layout is the same in every pass that draws with it.
        if (material)
            materials[*p.material] = p.capabilities.at("material");
    }

    // The framebuffer schemas the passes use: each target's format (the
    // Target's second type argument) and the schema's options.
    std::map<std::string, Framebuffer> framebuffers;
    for (auto &p : passes)
    {
        std::vector<std::string> names = {p.write.framebuffer};
        for (auto &[slot, read] : p.reads)
            names.push_back(read.framebuffer);
        for (auto &name : names)
        {
            if (framebuffers.count(name))
                continue;
            // Any access works for the description; a target's format is its type.
            TypeReflection *schema = layout->findTypeByName((name + "<Write>").c_str());
            Framebuffer &fb = framebuffers[name];
            for (int i = 0; i < schema->getFieldCount(); i++)
                fb.targets[schema->getFieldByIndex(i)->getName()] = baseName(fullName(schema->getFieldByIndex(i)->getType()));
            fb.options = options(schema, layout, enums);
        }
    }

    json out;
    out["materials"] = materials;
    out["framebuffers"] = framebuffers;
    out["passes"] = passes;
    std::cout << out.dump(2) << "\n";

    return 0;
}