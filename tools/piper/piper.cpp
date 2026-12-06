#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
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
static std::vector<std::string> extractConcretePassTypes(IModule *module)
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
static void uniformFields(TypeLayoutReflection *type, json &fields, const std::string &prefix = "", size_t base = 0)
{
    for (unsigned i = 0; i < type->getFieldCount(); i++)
    {
        VariableLayoutReflection *f = type->getFieldByIndex(i);
        if (f->getTypeLayout()->getSize() == 0)
            continue;
        std::string name = prefix + f->getName();
        size_t offset = base + f->getOffset();
        if (f->getTypeLayout()->getKind() == TypeReflection::Kind::Struct)
            uniformFields(f->getTypeLayout(), fields, name + ".", offset);
        else
            fields[name] = {{"offset", offset}, {"type", fullName(f->getType())}};
    }
}

// Records every buffer and texture under `var`. A buffer is named for its
// variable (`frame`, `view`, `pass`, `material`, ...), a texture by its path
// from the buffer it is in (`pass.hdri`, `material.albedoMap`). Every buffer's
// contents go into `layouts` once, keyed by type, since a type is laid out the
// same in every pass that binds it.
//
// Slang gives each offset relative to its parent, so `base` is the binding
// where the parent starts.
static void reflectBindings(VariableLayoutReflection *var, size_t base, const std::string &path, json &program, json &layouts)
{
    TypeLayoutReflection *type = var->getTypeLayout();
    size_t at = base + binding(var);
    std::string name = path + var->getName();
    switch (type->getKind())
    {
    case TypeReflection::Kind::ConstantBuffer:
    {
        VariableLayoutReflection *element = type->getElementVarLayout();
        TypeLayoutReflection *data = element->getTypeLayout();
        json &buffer = program["buffers"][var->getName()];
        buffer["type"] = fullName(data->getType());
        if (data->getSize() > 0)
        {
            buffer["binding"] = at + binding(type->getContainerVarLayout());
            json &layout = layouts[buffer["type"]];
            layout["size"] = data->getSize();
            uniformFields(data, layout["fields"]);
        }
        size_t contents = at + binding(element);
        for (unsigned i = 0; i < data->getFieldCount(); i++)
            reflectBindings(data->getFieldByIndex(i), contents, std::string(var->getName()) + ".", program, layouts);
        break;
    }
    case TypeReflection::Kind::Resource:
        program["textures"][name] = at;
        break;
    case TypeReflection::Kind::Struct:
        for (unsigned i = 0; i < type->getFieldCount(); i++)
            reflectBindings(type->getFieldByIndex(i), at, name + ".", program, layouts);
        break;
    default:
        break;
    }
}

static json reflectProgram(ProgramLayout *layout, json &layouts)
{
    json program = {{"buffers", json::object()}, {"textures", json::object()}, {"outputs", json::object()}};

    for (unsigned i = 0; i < layout->getParameterCount(); i++)
        reflectBindings(layout->getParameterByIndex(i), 0, "", program, layouts);

    // Entry-point parameters are laid out after the globals.
    EntryPointReflection *entry = layout->getEntryPointByIndex(0);
    for (unsigned i = 0; i < entry->getParameterCount(); i++)
        reflectBindings(entry->getParameterByIndex(i), binding(entry->getVarLayout()), "", program, layouts);

    // Each output field is a target: its location, and its format from its
    // attribute (RGBA8 when it has none).
    VariableLayoutReflection *result = entry->getResultVarLayout();
    for (unsigned i = 0; i < result->getTypeLayout()->getFieldCount(); i++)
    {
        VariableLayoutReflection *target = result->getTypeLayout()->getFieldByIndex(i);
        VariableReflection *var = target->getVariable();
        std::string format = var->getUserAttributeCount() ? var->getUserAttributeByIndex(0)->getName() : "RGBA8";
        program["outputs"][target->getName()] = {
            {"location", target->getOffset(ParameterCategory::VaryingOutput)}, {"format", format}};
    }

    return program;
}

struct ShaderCompiler
{
    ComPtr<IGlobalSession> globalSession;
    ComPtr<ISession> session;
    IModule *engineModule = nullptr;
    ComPtr<IEntryPoint> vert, frag;

    explicit ShaderCompiler(const std::string &engineDir)
    {
        const char *searchPaths[] = {engineDir.c_str()};

        createGlobalSession(globalSession.writeRef());

        TargetDesc target;
        target.format = SLANG_GLSL;
        target.profile = globalSession->findProfile("glsl_460");

        SessionDesc desc;
        desc.targets = &target;
        desc.targetCount = 1;
        desc.searchPaths = searchPaths;
        desc.searchPathCount = 1;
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

    std::string generatePipelineJson(const char *moduleName, const char *userCode)
    {
        std::string namePlusSlang(moduleName);
        namePlusSlang += ".slang";

        ComPtr<IBlob> diag;
        IModule *userModule = session->loadModuleFromSourceString(moduleName, namePlusSlang.c_str(), userCode, diag.writeRef());
        if (!userModule)
        {
            printDiagnostics(diag);
            return "";
        }

        json layouts = json::object(), programs = json::object();
        for (const std::string &name : extractConcretePassTypes(userModule))
        {
            TypeReflection *pass = userModule->getLayout()->findTypeByName(name.c_str());
            ComPtr<IComponentType> vert = link(this->vert, userModule, pass);
            ComPtr<IComponentType> frag = link(this->frag, userModule, pass);
            if (!vert || !frag)
                continue;

            json program = reflectProgram(frag->getLayout(), layouts);
            program["vert"] = ShaderCompiler::code(vert);
            program["frag"] = ShaderCompiler::code(frag);
            programs[name] = program;

            // Check for blend requirements
            programs[name]["blend_mode"] = "opaque";

            for (unsigned int i = 0; i < pass->getUserAttributeCount(); i++) {
                slang::UserAttribute *attr = pass->getUserAttributeByIndex(i);
                if(!strcmp(attr->getName(), "Blend")) {
                    int val;
                    attr->getArgumentValueInt(0, &val);
                    if(val == 1) {
                        programs[name]["blend_mode"] = "alpha_over";
                    } else if(val == 2) {
                        programs[name]["blend_mode"] = "additive";
                    }

                }

            }
        }

        return json{{"layouts", layouts}, {"programs", programs}}.dump(2);
    }
};

int main(int argc, char *argv[])
{
    if (argc < 3)
    {
        std::cerr << "Usage: piper <shader engine directory> <user module>\n";
        return 1;
    }

    ShaderCompiler compiler(argv[1]);
    if (!compiler.engineModule)
        return 1;

    std::ifstream fin(argv[2]);
    if (!fin)
    {
        std::cerr << "Cannot open " << argv[2] << "\n";
        return 1;
    }
    std::stringstream source;
    source << fin.rdbuf();

    std::string name = std::filesystem::path(argv[2]).stem().string();
    std::string pipeline = compiler.generatePipelineJson(name.c_str(), source.str().c_str());
    if (pipeline.empty())
        return 1;

    std::cout << pipeline << "\n";
    return 0;
}
