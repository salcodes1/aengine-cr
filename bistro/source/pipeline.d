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
    uint[string] textures;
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
    Output[string] outputs;

    this(JSONValue json)
    {
        foreach (role, value; json["buffers"].object)
        {
            Buffer buffer = Buffer(value["type"].str);
            if (auto binding = "binding" in value)
                buffer.binding = cast(int) binding.integer;
            if (auto textures = "textures" in value)
                foreach (name, unit; textures.object)
                    buffer.textures[name] = cast(uint) unit.integer;
            buffers[role] = buffer;
        }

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
    }

    void use()
    {
        glUseProgram(programID);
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

    void bindTexture(string role, string name, uint texture)
    {
        assert(role in buffers && name in buffers[role].textures, "Texture not found: " ~ role ~ "." ~ name);
        glBindTextureUnit(buffers[role].textures[name], texture);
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
}
