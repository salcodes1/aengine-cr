#include <iostream>
#include <string>
#include <vector>

#include "slang.h"
#include "slang-com-ptr.h"
#include "json.hpp"

using namespace slang;
using json = nlohmann::json;
using Slang::ComPtr;

static std::string fullName(TypeReflection *t)
{
    ComPtr<IBlob> name;
    t->getFullName(name.writeRef());
    return (const char *)name->getBufferPointer();
}

static void printDiagnostics(IBlob *diag)
{
    if (diag)
        std::cerr << (const char *)diag->getBufferPointer();
}

// Loads the shader modules and compiles a pass type through the engine's
// vert<P>/frag<P> entry points.
struct ShaderCompiler
{
    ComPtr<IGlobalSession> globalSession;
    ComPtr<ISession> session;
    IModule *engineModule = nullptr;
    ComPtr<IEntryPoint> vert, frag;

    explicit ShaderCompiler(const std::string &shaderDir)
    {
        std::string engineDir = shaderDir + "/engine";
        const char *searchPaths[] = {shaderDir.c_str(), engineDir.c_str()};

        createGlobalSession(globalSession.writeRef());

        TargetDesc target;
        target.format = SLANG_GLSL;
        target.profile = globalSession->findProfile("glsl_460");

        SessionDesc desc;
        desc.targets = &target;
        desc.targetCount = 1;
        desc.searchPaths = searchPaths;
        desc.searchPathCount = 2;
        globalSession->createSession(desc, session.writeRef());

        engineModule = loadModule("engine");
        if (engineModule)
        {
            engineModule->findEntryPointByName("vert", vert.writeRef());
            engineModule->findEntryPointByName("frag", frag.writeRef());
        }
    }

    IModule *loadModule(const char *name)
    {
        ComPtr<IBlob> diag;
        IModule *module = session->loadModule(name, diag.writeRef());
        if (!module)
            printDiagnostics(diag);
        return module;
    }

    // One stage specialized with the pass and linked on its own, so both
    // stages number their bindings from 0 and agree on them. The modules are
    // part of the program so their global parameters get laid out.
    ComPtr<IComponentType> link(IEntryPoint *stage, IModule *userModule, TypeReflection *pass)
    {
        SpecializationArg arg = SpecializationArg::fromType(pass);
        ComPtr<IComponentType> specialized, program, linked;
        ComPtr<IBlob> diag;
        if (SLANG_FAILED(stage->specialize(&arg, 1, specialized.writeRef(), diag.writeRef())))
        {
            printDiagnostics(diag);
            return nullptr;
        }
        IComponentType *parts[] = {engineModule, userModule, specialized};
        if (SLANG_FAILED(session->createCompositeComponentType(parts, 3, program.writeRef(), diag.writeRef())) ||
            SLANG_FAILED(program->link(linked.writeRef(), diag.writeRef())))
        {
            printDiagnostics(diag);
            return nullptr;
        }
        return linked;
    }

    static std::string code(IComponentType *linked)
    {
        ComPtr<IBlob> code, diag;
        if (SLANG_FAILED(linked->getEntryPointCode(0, 0, code.writeRef(), diag.writeRef())))
        {
            printDiagnostics(diag);
            return "";
        }
        return (const char *)code->getBufferPointer();
    }
};

// Every way to fill `count` type arguments from `structs`: "A", "A, B", ...
static std::vector<std::string> argumentLists(const std::vector<std::string> &structs, unsigned count)
{
    std::vector<std::string> lists = {""};
    for (unsigned i = 0; i < count; i++)
    {
        std::vector<std::string> longer;
        for (auto &list : lists)
            for (auto &s : structs)
                longer.push_back(list.empty() ? s : list + ", " + s);
        lists = longer;
    }
    return lists;
}

// Every concrete pass type in `module`: each struct, and each generic applied
// to every combination of structs. findTypeByName returns null when a
// generic's constraints aren't met, so whatever resolves and is an
// IRenderPass is a pass.
static std::vector<std::string> passTypes(IModule *module)
{
    std::vector<std::string> structs, passes;
    std::vector<std::pair<std::string, unsigned>> generics; // name, type parameter count
    DeclReflection *decls = module->getModuleReflection();
    for (unsigned i = 0; i < decls->getChildrenCount(); i++)
    {
        DeclReflection *d = decls->getChild(i);
        if (!d->getName())
            continue; // imports, generic extensions
        if (d->getKind() == DeclReflection::Kind::Struct)
            structs.push_back(d->getName());
        else if (d->getKind() == DeclReflection::Kind::Generic)
            generics.push_back({d->getName(), d->asGeneric()->getTypeParameterCount()});
    }

    std::vector<std::string> candidates = structs;
    for (auto &[generic, count] : generics)
        for (auto &args : argumentLists(structs, count))
            candidates.push_back(generic + "<" + args + ">");

    ProgramLayout *layout = module->getLayout();
    TypeReflection *iRenderPass = layout->findTypeByName("IRenderPass");
    for (auto &name : candidates)
        if (TypeReflection *t = layout->findTypeByName(name.c_str()); t && layout->isSubType(t, iRenderPass))
            passes.push_back(name);
    return passes;
}

static size_t binding(VariableLayoutReflection *v)
{
    return v->getOffset(ParameterCategory::DescriptorTableSlot);
}

// The plain-data fields of a buffer's contents and their byte offsets
// (getSize()/getOffset() default to the Uniform category). Resource fields
// take no uniform space and are left out.
static json uniformLayout(TypeLayoutReflection *type)
{
    json fields = json::object();
    for (unsigned i = 0; i < type->getFieldCount(); i++)
    {
        VariableLayoutReflection *f = type->getFieldByIndex(i);
        if (f->getTypeLayout()->getSize() > 0)
            fields[f->getName()] = {{"offset", f->getOffset()}, {"type", fullName(f->getType())}};
    }
    return {{"size", type->getSize()}, {"fields", fields}};
}

// Lists the bindings of a linked stage, each named for its role, and the
// targets it renders. A role is a variable's name: a global (`frame`,
// `object`), a buffer field of the pass (`material`, `light`, ...), or
// `pass` for the pass's own plain data. Every buffer's contents go into
// `layouts` once, keyed by type, since a type is laid out the same in every
// pass that binds it.
//
// Slang gives each offset relative to its parent, so a binding is the sum of
// the offsets along its path.
static json reflectRoles(ProgramLayout *layout, json &layouts)
{
    json roles = json::object();

    // `var` is a ConstantBuffer whose parent starts at binding `base`.
    auto bindBuffer = [&](const std::string &role, VariableLayoutReflection *var, size_t base)
    {
        TypeLayoutReflection *buffer = var->getTypeLayout();
        TypeLayoutReflection *data = buffer->getElementTypeLayout();
        std::string type = fullName(data->getType());
        layouts[type] = uniformLayout(data);
        roles[role] = {{"type", type}, {"binding", base + binding(var) + binding(buffer->getContainerVarLayout())}};
    };

    for (unsigned i = 0; i < layout->getParameterCount(); i++)
        bindBuffer(layout->getParameterByIndex(i)->getName(), layout->getParameterByIndex(i), 0);

    EntryPointReflection *entry = layout->getEntryPointByIndex(0);
    VariableLayoutReflection *pass = nullptr;
    for (unsigned i = 0; i < entry->getParameterCount(); i++)
        if (std::string(entry->getParameterByIndex(i)->getName()) == "pass")
            pass = entry->getParameterByIndex(i);

    // Entry-point parameters are laid out after the globals.
    size_t entryStart = binding(entry->getVarLayout());
    VariableLayoutReflection *contents = pass->getTypeLayout()->getElementVarLayout();
    TypeLayoutReflection *passType = contents->getTypeLayout();
    size_t fieldsStart = entryStart + binding(pass) + binding(contents);

    // The pass's own plain data is a uniform block of its own, if it has any.
    if (passType->getSize() > 0)
        bindBuffer("pass", pass, entryStart);

    for (unsigned i = 0; i < passType->getFieldCount(); i++)
    {
        VariableLayoutReflection *field = passType->getFieldByIndex(i);
        auto kind = field->getTypeLayout()->getKind();
        if (kind == TypeReflection::Kind::ConstantBuffer)
            bindBuffer(field->getName(), field, fieldsStart);
        else if (kind == TypeReflection::Kind::Resource) // a target some pass renders, read by name
            roles["inputs"][field->getName()] = fieldsStart + binding(field);
    }

    // Each output field is a target: its location, and its format from its
    // attribute (RGBA8 when it has none).
    VariableLayoutReflection *result = entry->getResultVarLayout();
    for (unsigned i = 0; i < result->getTypeLayout()->getFieldCount(); i++)
    {
        VariableLayoutReflection *target = result->getTypeLayout()->getFieldByIndex(i);
        VariableReflection *var = target->getVariable();
        std::string format = var->getUserAttributeCount() ? var->getUserAttributeByIndex(0)->getName() : "RGBA8";
        roles["outputs"][target->getName()] = {
            {"location", target->getOffset(ParameterCategory::VaryingOutput)}, {"format", format}};
    }
    return roles;
}

int main(int argc, char *argv[])
{
    if (argc < 2)
    {
        std::cerr << "Please specify the shaders directory!\n";
        return 1;
    }

    ShaderCompiler compiler(argv[1]);
    IModule *demoModule = compiler.engineModule ? compiler.loadModule("demo") : nullptr;
    if (!demoModule)
        return 1;

    json layouts = json::object(), programs = json::object();
    for (const std::string &name : passTypes(demoModule))
    {
        TypeReflection *pass = demoModule->getLayout()->findTypeByName(name.c_str());
        ComPtr<IComponentType> vert = compiler.link(compiler.vert, demoModule, pass);
        ComPtr<IComponentType> frag = compiler.link(compiler.frag, demoModule, pass);
        if (!vert || !frag)
            continue;

        // Both stages bind the same pass struct, so the fragment stage's
        // bindings stand for the program's.
        json program = reflectRoles(frag->getLayout(), layouts);
        program["vert"] = ShaderCompiler::code(vert);
        program["frag"] = ShaderCompiler::code(frag);
        programs[name] = program;
    }

    std::cout << json{{"layouts", layouts}, {"programs", programs}}.dump(2) << "\n";
    return 0;
}
