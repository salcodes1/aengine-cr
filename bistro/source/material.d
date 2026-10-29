module material;

import texture;
import pipeline;
import uniform_block;

class PBRMaterial
{
    UniformBlock block;
    Texture map_albedo;
    Texture map_normal;

    private static Texture default_albedo;
    private static Texture default_normal;

    this(Pipeline pipeline,
        Texture albedo,
        Texture normal,
        float metallic = 0.0f,
        float roughness = 0.5f)
    {
        if (default_albedo is null)
        {
            ubyte[4] white = [255, 255, 255, 255];
            ubyte[4] flat = [128, 128, 255, 255];
            default_albedo = new Texture(white);
            default_normal = new Texture(flat);
        }

        this.map_albedo = albedo !is null ? albedo : default_albedo;
        this.map_normal = normal !is null ? normal : default_normal;

        block = pipeline.block("PBRMaterial");
        block.set("metallic", metallic);
        block.set("roughness", roughness);
        block.upload();
    }

    void bind(Program program)
    {
        string role = program.role_of(block.type);
        program.bind(role, block);
        program.bindTexture(role ~ ".albedoMap", map_albedo.textureID);
        program.bindTexture(role ~ ".normalMap", map_normal.textureID);
    }
}
