module render_target;

import bindbc.opengl;

import pipeline;

class RenderTarget
{
    GLuint texture;
    int width, height;

    this(string format, int width, int height)
    {
        this.width = width;
        this.height = height;

        glCreateTextures(GL_TEXTURE_2D, 1, &texture);
        glTextureStorage2D(texture, 1, internal_format(format), width, height);
        glTextureParameteri(texture, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTextureParameteri(texture, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTextureParameteri(texture, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTextureParameteri(texture, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }

    ~this()
    {
        glDeleteTextures(1, &texture);
    }

    private static GLenum internal_format(string format)
    {
        switch (format)
        {
        case "RGBA8":
            return GL_RGBA8;
        case "RGBA16F":
            return GL_RGBA16F;
        case "RGBA32F":
            return GL_RGBA32F;
        case "RGB10A2":
            return GL_RGB10_A2;
        case "R32F":
            return GL_R32F;
        default:
            assert(0, "Unknown target format: " ~ format);
        }
    }
}

class Framebuffer
{
    GLuint fbo;
    GLuint depth;
    int width, height;

    this(int width, int height)
    {
        this.width = width;
        this.height = height;
    }

    this(Program writer, RenderTarget[string] attachments, bool with_depth)
    {
        glCreateFramebuffers(1, &fbo);

        GLenum[] draw_buffers;
        foreach (name, target; attachments)
        {
            width = target.width;
            height = target.height;

            uint location = writer.outputs[name].location;
            glNamedFramebufferTexture(fbo, GL_COLOR_ATTACHMENT0 + location, target.texture, 0);
            if (draw_buffers.length <= location)
                draw_buffers.length = location + 1;
            draw_buffers[location] = GL_COLOR_ATTACHMENT0 + location;
        }
        glNamedFramebufferDrawBuffers(fbo, cast(GLsizei) draw_buffers.length, draw_buffers.ptr);

        if (with_depth)
        {
            glCreateRenderbuffers(1, &depth);
            glNamedRenderbufferStorage(depth, GL_DEPTH_COMPONENT32F, width, height);
            glNamedFramebufferRenderbuffer(fbo, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, depth);
        }
    }

    void bind(bool clear)
    {
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glViewport(0, 0, width, height);
        if (clear)
            glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    }

    ~this()
    {
        if (fbo != 0)
            glDeleteFramebuffers(1, &fbo);
        if (depth != 0)
            glDeleteRenderbuffers(1, &depth);
    }
}
