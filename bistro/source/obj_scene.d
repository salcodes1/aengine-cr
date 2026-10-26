module obj_scene;

import material;
import camera;
import linear;
import std.stdio;
import std.string;
import std.conv;
import std.array;
import texture;
import std.path;
import pipeline;

import bindbc.opengl;

class ObjMesh
{
    string name;
    string material_name;
    Vertex[] vertices;
    GLuint[] indices;

    GLuint vao;
    GLuint vbo;
    GLuint ebo;

    public this(string name)
    {
        this.name = name;
        glCreateVertexArrays(1, &vao);
        glCreateBuffers(1, &vbo);
        glCreateBuffers(1, &ebo);

        glVertexArrayVertexBuffer(vao, 0, vbo, 0, Vertex.sizeof);
        glVertexArrayElementBuffer(vao, ebo);

        glEnableVertexArrayAttrib(vao, 0);
        glVertexArrayAttribFormat(vao, 0, 3, GL_FLOAT, GL_FALSE, 0);
        glVertexArrayAttribBinding(vao, 0, 0);

        glEnableVertexArrayAttrib(vao, 1);
        glVertexArrayAttribFormat(vao, 1, 3, GL_FLOAT, GL_FALSE, vec3.sizeof + vec2.sizeof);
        glVertexArrayAttribBinding(vao, 1, 0);

        glEnableVertexArrayAttrib(vao, 2);
        glVertexArrayAttribFormat(vao, 2, 2, GL_FLOAT, GL_FALSE, vec3.sizeof);
        glVertexArrayAttribBinding(vao, 2, 0);
    }

    public void update_buffers()
    {
        glNamedBufferData(vbo, vertices.length * Vertex.sizeof, vertices.ptr, GL_STATIC_DRAW);
        glNamedBufferData(ebo, indices.length * GLuint.sizeof, indices.ptr, GL_STATIC_DRAW);
    }

    public void render()
    {
        glBindVertexArray(vao);
        glDrawElements(GL_TRIANGLES, cast(GLsizei) indices.length, GL_UNSIGNED_INT, null);
    }

}

struct Vertex
{
    vec3 position;
    vec2 uv;
    vec3 normal;
}

final class ObjScene
{
    ObjMesh[] meshes;
    PBRMaterial[string] materials;
    Camera camera;

    private Pipeline pipeline;

    public this(string path, Pipeline pipeline)
    {
        this.pipeline = pipeline;
        camera = new Camera();

        parseObj(path);
        foreach (ObjMesh mesh; meshes)
            mesh.update_buffers();
    }

    void parseObj(string path)
    {
        auto positions = appender!(vec3[]);
        auto uvs = appender!(vec2[]);
        auto normals = appender!(vec3[]);

        int current = -1;

        foreach (raw_line; File(path).byLine)
        {
            string line = raw_line.strip.idup;
            if (line.length == 0 || line[0] == '#')
                continue;

            if (line.startsWith("v "))
            {
                auto p = parseFloats(line[2 .. $]);
                positions ~= vec3(p[0], p[1], p[2]);
            }
            else if (line.startsWith("vt "))
            {
                auto p = parseFloats(line[3 .. $]);
                uvs ~= vec2(p[0], p[1]);
            }
            else if (line.startsWith("vn "))
            {
                auto p = parseFloats(line[3 .. $]);
                normals ~= vec3(p[0], p[1], p[2]);
            }

            else if (line.startsWith("g "))
            {
                string name = line[2 .. $].strip;

                if (name.length == 0 || name == "default")
                    continue;

                meshes ~= new ObjMesh(name);
                writeln("Loaded mesh: ", name);
                current = cast(int) meshes.length - 1;
            }

            else if (line.startsWith("usemtl "))
            {
                if (current >= 0)
                    meshes[current].material_name = line[7 .. $].strip;
            }

            else if (line.startsWith("f "))
            {
                if (current < 0)
                {

                    meshes ~= new ObjMesh("_default");
                    current = 0;
                }

                FaceVertex[] fverts = parseFace(line[2 .. $]);

                for (int i = 1; i + 1 < fverts.length; i++)
                {
                    FaceVertex[3] tri = [fverts[0], fverts[i], fverts[i + 1]];
                    foreach (fv; tri)
                        appendVertex(meshes[current],
                            fv,
                            positions.data,
                            uvs.data,
                            normals.data);
                }
            }
            else if (line.startsWith("mtllib "))
            {
                import std.path : dirName, buildPath;

                string mtl_path = buildPath(path.dirName, line[7 .. $].strip);
                parseMtl(mtl_path, pipeline);
            }

        }
    }

    void parseMtl(string path, Pipeline pipeline)
    {
        struct MtlData
        {
            string name;
            string map_albedo_path;
            string map_normal_path;
            float metallic = 0.0f;
            float roughness = 0.5f;
        }

        MtlData current;
        bool has_current = false;

        void flush()
        {
            if (!has_current)
                return;

            Texture albedo = current.map_albedo_path.length
                ? new Texture(dirName(path) ~ "/" ~ current.map_albedo_path) : null;

            Texture normal = current.map_normal_path.length
                ? new Texture(dirName(path) ~ "/" ~ current.map_normal_path) : null;

            materials[current.name] = new PBRMaterial(
                pipeline, albedo, normal,
                current.metallic, current.roughness);

            writeln("Loaded material: ", current.name);
        }

        foreach (raw_line; File(path).byLine)
        {
            string line = raw_line.strip.idup;
            if (line.length == 0 || line[0] == '#')
                continue;

            if (line.startsWith("newmtl "))
            {
                flush();
                current = MtlData.init;
                current.name = line[7 .. $].strip;
                has_current = true;
            }
            else if (line.startsWith("map_Kd "))
                current.map_albedo_path = extractTexturePath(line[7 .. $]);

            else if (line.startsWith("map_Bump "))
                current.map_normal_path = extractTexturePath(line[9 .. $]);

            else if (line.startsWith("Pr "))
                current.roughness = line[3 .. $].strip.to!float;

            else if (line.startsWith("Pm "))
                current.metallic = line[3 .. $].strip.to!float;
        }

        flush();
    }
}

private struct FaceVertex
{
    int pos_idx = -1;
    int uv_idx = -1;
    int nor_idx = -1;
}

private void appendVertex(ref ObjMesh mesh,
    FaceVertex fv,
    vec3[] positions,
    vec2[] uvs,
    vec3[] normals)
{
    Vertex v;

    if (fv.pos_idx >= 0)
        v.position = positions[fv.pos_idx];
    if (fv.uv_idx >= 0)
        v.uv = uvs[fv.uv_idx];
    if (fv.nor_idx >= 0)
        v.normal = normals[fv.nor_idx];

    uint idx = cast(uint) mesh.vertices.length;
    mesh.vertices ~= v;
    mesh.indices ~= idx;
}

private FaceVertex[] parseFace(string s)
{
    auto result = appender!(FaceVertex[]);
    foreach (token; s.split())
    {
        auto parts = token.split("/");
        FaceVertex fv;

        fv.pos_idx = parts[0].length ? parts[0].to!int - 1 : -1;

        if (parts.length > 1)
            fv.uv_idx = parts[1].length ? parts[1].to!int - 1 : -1;

        if (parts.length > 2)
            fv.nor_idx = parts[2].length ? parts[2].to!int - 1 : -1;

        result ~= fv;
    }
    return result.data;
}

private float[] parseFloats(string s)
{
    auto result = appender!(float[]);
    foreach (token; s.split())
        result ~= token.to!float;
    return result.data;
}

private string extractTexturePath(string s)
{
    auto tokens = s.strip.split();
    auto result = appender!(string[]);

    int i = 0;
    while (i < tokens.length)
    {
        if (tokens[i].startsWith("-"))
            i += 2;
        else
        {
            result ~= tokens[i];
            i++;
        }
    }

    return result.data.join(" ");
}
