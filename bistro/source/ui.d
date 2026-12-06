module ui;

import std.algorithm : min;
import linear;

import pipeline;
import uniform_block;
import texture;

interface UIElement
{
    Program get_program();
    void bind();
}

class UIRect : UIElement
{
    private Program program;
    private UniformBlock bbox;
    private UniformBlock settings;

    this(Pipeline pipeline, vec2 tl, vec2 br, vec4 color)
    {
        program = pipeline["UIRectPass<UIRectSolid>"];
        bbox = pipeline.block("UIRect");
        settings = pipeline.block("UIRectSolid.Settings");

        set_bounds(tl, br);
        set_color(color);
    }

    void set_bounds(vec2 tl, vec2 br)
    {
        bbox.set("tl", tl);
        bbox.set("br", br);
        bbox.upload();
    }

    void set_color(vec4 color)
    {
        settings.set("color", color);
        settings.upload();
    }

    Program get_program()
    {
        return program;
    }

    void bind()
    {
        program.bind("ui_settings", settings);
        program.bind("bbox", bbox);
    }
}

class TextLine : UIElement
{
    private static Texture default_font;

    private Program program;
    private UniformBlock bbox;
    private UniformBlock text_data;
    private Texture font_atlas;

    vec2 tl, br;

    private vec2 pos;
    private float char_height;
    private float screen_aspect;
    private size_t current_length;

    private enum float GLYPH_SIZE = 32.0f / 56.0f;
    private enum size_t MAX_CHARS = 256;

    this(Pipeline pipeline,
        string text,
        vec2 pos,
        float char_height,
        vec4 color,
        Texture font_atlas = null,
        float screen_aspect = 16.0f / 9.0f)
    {
        if (font_atlas is null)
        {
            if (default_font is null)
                default_font = new Texture("./media/fonts/SourceCodePro-bitmap.png");
            font_atlas = default_font;
        }

        this.font_atlas = font_atlas;
        this.pos = pos;
        this.char_height = char_height;
        this.screen_aspect = screen_aspect;

        program = pipeline["UIRectPass<UITextLineRender>"];
        bbox = pipeline.block("UIRect");
        text_data = pipeline.block("UITextLineRender.TextData");

        set_color(color);
        set_text(text);
    }

    void set_text(string text)
    {
        size_t len = min(text.length, MAX_CHARS);
        current_length = len;

        text_data.set("length", cast(uint) len);
        for (size_t i = 0; i < len; i++)
            text_data.set("text", i, cast(uint) text[i]);
        text_data.upload();

        update_bounds();
    }

    void set_position(vec2 pos, float char_height)
    {
        this.pos = pos;
        this.char_height = char_height;
        update_bounds();
    }

    void set_color(vec4 color)
    {
        text_data.set("color", color);
        text_data.upload();
    }

    Program get_program()
    {
        return program;
    }

    void bind()
    {
        program.bind("textData", text_data);
        program.bind("bbox", bbox);
        program.bindTexture("rect.fontAtlas", font_atlas.textureID);
    }

    private void update_bounds()
    {
        float char_w = char_height * GLYPH_SIZE / screen_aspect;
        tl = pos;
        br = vec2(pos.x + current_length * char_w, pos.y + char_height);
        bbox.set("tl", tl);
        bbox.set("br", br);
        bbox.upload();
    }
}

class UIGraph : UIElement
{
    private Program program;
    private UniformBlock bbox;
    private UniformBlock graph_data;
    private uint head = 0;
    private float max_value;

    private enum uint N = 128;

    this(Pipeline pipeline,
        vec2 tl,
        vec2 br,
        float max_value = 144.0f,
        float ref_value = 60.0f,
        vec4 bg_color = vec4(0.0f, 0.0f, 0.0f, 0.05f),
        vec4 fill_color = vec4(0.2f, 0.85f, 0.65f, 1.0f),
        vec4 line_color = vec4(0.1f, 1.0f, 0.6f, 1.0f))
    {
        this.max_value = max_value;

        program = pipeline["UIRectPass<UIGraph>"];
        bbox = pipeline.block("UIRect");
        graph_data = pipeline.block("UIGraph.Data");

        set_bounds(tl, br);
        graph_data.set("head", head);
        graph_data.set("maxValue", max_value);
        graph_data.set("refValue", ref_value);
        graph_data.set("bgColor", bg_color);
        graph_data.set("fillColor", fill_color);
        graph_data.set("lineColor", line_color);
        graph_data.upload();
    }

    void set_bounds(vec2 tl, vec2 br)
    {
        bbox.set("tl", tl);
        bbox.set("br", br);
        bbox.upload();
    }

    void push(float value)
    {
        if (value > max_value)
        {
            max_value = value * 1.1f;
            graph_data.set("maxValue", max_value);
        }

        graph_data.set("samples", head, value);

        head = (head + 1) % N;
        graph_data.set("head", head);
        graph_data.upload();
    }

    Program get_program()
    {
        return program;
    }

    void bind()
    {
        program.bind("graphData", graph_data);
        program.bind("bbox", bbox);
    }
}
