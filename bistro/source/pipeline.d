module pipeline;

import bindbc.opengl;
import std.json;
import std.file : readText;
import std.string : toStringz, fromStringz;

import uniform_block;

struct Field
{
    size_t offset;
    string type;
}

struct Layout
{
    size_t size;
    Field[string] fields;
}

struct Buffer
{
    string type;
    int binding = -1;
}

struct Output
{
    uint location;
    string format;
}

final class Pipeline
{
    Layout[string] layouts;
    Program[string] programs;

    this(string path)
    {
        JSONValue json = parseJSON(readText(path));

        foreach (type, layout; json["layouts"].object)
        {
            Layout l = Layout(cast(size_t) layout["size"].integer);
            foreach (name, field; layout["fields"].object)
                l.fields[name] = Field(cast(size_t) field["offset"].integer, field["type"].str);
            layouts[type] = l;
        }

        foreach (name, program; json["programs"].object)
            programs[name] = new Program(program);
    }

    Program opIndex(string name)
    {
        assert(name in programs, "Program not found: " ~ name);
        return programs[name];
    }

    UniformBlock block(string type)
    {
        assert(type in layouts, "Layout not found: " ~ type);
        return new UniformBlock(type, layouts[type]);
    }
}

final class Program
{
    uint programID;
    Buffer[string] buffers;
    uint[string] textures;
    Output[string] outputs;
    string blend_mode;

    this(JSONValue json)
    {
        foreach (role, value; json["buffers"].object)
        {
            Buffer buffer = Buffer(value["type"].str);
            if (auto binding = "binding" in value)
                buffer.binding = cast(int) binding.integer;
            buffers[role] = buffer;
        }

        foreach (path, unit; json["textures"].object)
            textures[path] = cast(uint) unit.integer;

        foreach (name, output; json["outputs"].object)
            outputs[name] = Output(cast(uint) output["location"].integer, output["format"].str);

        uint vert = compile(GL_VERTEX_SHADER, json["vert"].str);
        uint frag = compile(GL_FRAGMENT_SHADER, json["frag"].str);

        programID = glCreateProgram();
        glAttachShader(programID, vert);
        glAttachShader(programID, frag);
        glLinkProgram(programID);

        int status;
        glGetProgramiv(programID, GL_LINK_STATUS, &status);
        if (!status)
        {
            char[512] log;
            glGetProgramInfoLog(programID, 512, null, log.ptr);
            assert(0, "Shader link error: " ~ log.fromStringz);
        }

        glDeleteShader(vert);
        glDeleteShader(frag);

        blend_mode = json["blend_mode"].str;
    }

    void use()
    {
        glUseProgram(programID);
        set_blend_mode();

    }

    string role_of(string type)
    {
        foreach (role, buffer; buffers)
            if (buffer.type == type)
                return role;
        return null;
    }

    void bind(string role, UniformBlock block)
    {
        assert(role in buffers && buffers[role].binding >= 0, "Buffer not found: " ~ role);
        block.bind(buffers[role].binding);
    }

    void bindTexture(string path, uint texture)
    {
        assert(path in textures, "Texture not found: " ~ path);
        glBindTextureUnit(textures[path], texture);
    }

    private uint compile(GLenum type, string src)
    {
        uint id = glCreateShader(type);
        const char* ptr = src.toStringz;
        glShaderSource(id, 1, &ptr, null);
        glCompileShader(id);

        int status;
        glGetShaderiv(id, GL_COMPILE_STATUS, &status);
        if (!status)
        {
            char[512] log;
            glGetShaderInfoLog(id, 512, null, log.ptr);
            assert(0, "Shader compile error: " ~ log.fromStringz);
        }
        return id;
    }

    private void set_blend_mode() {
        final switch(blend_mode) {
            case "opaque": {
                glDisable(GL_BLEND);
                break;
            }
            case "alpha_over": {
                glEnable(GL_BLEND);
                glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
                break;
            }
            case "additive": {
                glEnable(GL_BLEND);
                glBlendFunc(GL_SRC_ALPHA, GL_ONE);
            }
        }
    }
}
