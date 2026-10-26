module texture;
import std.stdio, std.array, std.string;
import bindbc.sdl;
import bindbc.opengl;

class Texture
{
    uint textureID;

    public this(string path)
    {
        SDL_Surface* surface = IMG_Load(path.toStringz);

        assert(surface !is null, "Failed to load image: " ~ path);

        SDL_Surface* converted = SDL_ConvertSurface(surface, SDL_PIXELFORMAT_ABGR8888);
        SDL_FlipSurface(converted, SDL_FLIP_VERTICAL);

        assert(converted !is null, "Failed to convert surface format for: " ~ path);
        SDL_DestroySurface(surface);

        glCreateTextures(GL_TEXTURE_2D, 1, &textureID);

        glTextureStorage2D(textureID, 1, GL_RGBA8, converted.w, converted.h);

        glTextureParameteri(textureID, GL_TEXTURE_WRAP_S, GL_REPEAT);
        glTextureParameteri(textureID, GL_TEXTURE_WRAP_T, GL_REPEAT);
        glTextureParameteri(textureID, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTextureParameteri(textureID, GL_TEXTURE_MAG_FILTER, GL_LINEAR);

        glTextureSubImage2D(textureID, 0, 0, 0, converted.w, converted.h, GL_RGBA, GL_UNSIGNED_BYTE, converted
                .pixels);

        SDL_DestroySurface(converted);
    }

    public this(ubyte[4] rgba)
    {
        glCreateTextures(GL_TEXTURE_2D, 1, &textureID);
        glTextureStorage2D(textureID, 1, GL_RGBA8, 1, 1);
        glTextureParameteri(textureID, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTextureParameteri(textureID, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTextureSubImage2D(textureID, 0, 0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, rgba.ptr);
    }
}

class SkyboxTexture
{
    GLuint textureID;
    public this(string path)
    {
        SDL_Surface* surface = IMG_Load(path.toStringz);
        assert(surface !is null, "Failed to load skybox texture: " ~ path);

        SDL_Surface* converted = SDL_ConvertSurface(surface, SDL_PIXELFORMAT_RGB96_FLOAT);
        assert(converted !is null);
        SDL_DestroySurface(surface);

        glCreateTextures(GL_TEXTURE_2D, 1, &textureID);
        glTextureStorage2D(textureID, 1, GL_RGB32F, converted.w, converted.h);
        glTextureSubImage2D(textureID, 0, 0, 0, converted.w, converted.h,
            GL_RGB, GL_FLOAT, converted.pixels);
        glTextureParameteri(textureID, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTextureParameteri(textureID, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTextureParameteri(textureID, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTextureParameteri(textureID, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        SDL_DestroySurface(converted);
    }
}
