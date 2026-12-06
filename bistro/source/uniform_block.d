module uniform_block;

import bindbc.opengl;
import linear;

import pipeline : Layout;

final class UniformBlock
{
    uint ubo;
    string type;
    Layout layout;
    ubyte[] data;

    this(string type, Layout layout)
    {
        this.type = type;
        this.layout = layout;
        data = new ubyte[layout.size];
        glCreateBuffers(1, &ubo);
        glNamedBufferStorage(ubo, data.length, null, GL_DYNAMIC_STORAGE_BIT);
    }

    void set(T)(string field, T value)
    {
        auto f = field in layout.fields;
        assert(f !is null, "Uniform field not found: " ~ field);
        write_at(f.offset, value);
    }


    // for arrays inside constant buffer
    void set(T)(string field, size_t index, T value)
    {
        auto f = field in layout.fields;
        assert(f !is null, "Uniform field not found: " ~ field);
        write_at(f.offset + index * 16, value);
    }

    private void write_at(T)(size_t offset, T value)
    {
        static if (is(T == mat4))
            float[16] bytes = value.Data();
        else static if (is(T == vec3))
            float[3] bytes = [value.x, value.y, value.z];
        else static if (is(T == vec4))
            float[4] bytes = [value.x, value.y, value.z, value.w];
        else
            T bytes = value;

        data[offset .. offset + bytes.sizeof] = (cast(ubyte*)&bytes)[0 .. bytes.sizeof];
    }

    void upload()
    {
        glNamedBufferSubData(ubo, 0, data.length, data.ptr);
    }

    void bind(uint binding)
    {
        glBindBufferBase(GL_UNIFORM_BUFFER, binding, ubo);
    }

    ~this()
    {
        glDeleteBuffers(1, &ubo);
    }
}
