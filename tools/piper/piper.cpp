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

struct MaterialParameter
{
    std::string name;
    std::string type;
};

// A framebuffer target bound at `index`: a texture binding when read, an
// output location when written.
struct TargetBinding
{
    std::string framebuffer;
    std::string target;
    int index;
};

struct ConcretePass
{
    std::string name;
    std::optional<std::string> material; // the pass's Material capability, if it has one
    std::string vertProgram;
    std::string fragProgram;

    std::vector<TargetBinding> reads;
    std::vector<TargetBinding> writes;
    std::map<std::string, int> capabilities; // capability buffer field -> binding
};

NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(MaterialParameter, name, type)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(TargetBinding, framebuffer, target, index)
NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE(ConcretePass, name, material, vertProgram, fragProgram, reads, writes, capabilities)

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

// Index of the Target the leaf at the end of `path` belongs to, or -1.
// The variable before it holds the target, i.e. is the framebuffer.
static int targetIndex(const Path &path)
{
    for (int i = int(path.size()) - 1; i > 0; i--)
        if (baseName(fullName(path[i]->getTypeLayout()->getType())) == "Target")
            return i;
    return -1;
}

// Fills the pass's framebuffer reads and writes from the fragment stage: the
// Targets in its parameters are read (texture bindings), the Targets in its
// result are written (output locations).
static void reflect(EntryPointReflection *frag, ConcretePass &out)
{
    Path path;
    auto into = [](std::vector<TargetBinding> &bindings)
    {
        return [&bindings](const Path &p, size_t index)
        {
            int t = targetIndex(p);
            if (t > 0)
                bindings.push_back({baseName(fullName(p[t - 1]->getTypeLayout()->getType())), p[t]->getName(), int(index)});
        };
    };
    const auto slot = ParameterCategory::DescriptorTableSlot;
    for (int i = 0; i < frag->getParameterCount(); i++)
    {
        VariableLayoutReflection *param = frag->getParameterByIndex(i);
        walk(param, slot, 0, path, into(out.reads));

        // Capabilities are buffer fields of the pass (the one ConstantBuffer
        // parameter); Slang gives each its own binding.
        if (param->getTypeLayout()->getKind() != TypeReflection::Kind::ConstantBuffer)
            continue;
        VariableLayoutReflection *elem = param->getTypeLayout()->getElementVarLayout();
        // "self": the pass's own uniform block, which only exists if it has plain data
        if (elem->getTypeLayout()->getSize(ParameterCategory::Uniform) > 0)
            out.capabilities["self"] = int(param->getOffset(slot) +
                                           param->getTypeLayout()->getContainerVarLayout()->getOffset(slot));
        for (int j = 0; j < elem->getTypeLayout()->getFieldCount(); j++)
        {
            VariableLayoutReflection *f = elem->getTypeLayout()->getFieldByIndex(j);
            if (f->getTypeLayout()->getKind() == TypeReflection::Kind::ConstantBuffer)
                out.capabilities[f->getName()] = int(param->getOffset(slot) + elem->getOffset(slot) + f->getOffset(slot));
        }
    }
    walk(frag->getResultVarLayout(), ParameterCategory::VaryingOutput, 0, path, into(out.writes));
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
        reflect(fragLinked->getLayout()->getEntryPointByIndex(0), out);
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

    IModule *engineModule = session->loadModule("engine");
    IModule *demoModule = session->loadModule("demo");

    Compiler compiler{session, demoModule};
    engineModule->findEntryPointByName("vert", compiler.vert.writeRef());
    engineModule->findEntryPointByName("frag", compiler.frag.writeRef());

    ProgramLayout *layout = demoModule->getLayout();
    TypeReflection *iRenderPass = layout->findTypeByName("IRenderPass");
    TypeReflection *iAcceptsMaterial = layout->findTypeByName("IAcceptsMaterial");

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
    std::map<std::string, std::vector<MaterialParameter>> materials;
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
        if (!compiler.compile(t, p))
            continue;
        passes.push_back(p);

        if (material && !materials.count(*p.material))
        {
            auto &params = materials[*p.material];
            for (int i = 0; i < material->getFieldCount(); i++)
                params.push_back({material->getFieldByIndex(i)->getName(), fullName(material->getFieldByIndex(i)->getType())});
        }
    }

    json out;
    out["materials"] = materials;
    out["passes"] = passes;
    std::cout << out.dump(2) << "\n";

    return 0;
}