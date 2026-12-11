module renderer;

import bindbc.opengl;
import std.algorithm : any;
import std.datetime.stopwatch;
import std.format : format;
import linear;

import obj_scene;
import pipeline;
import uniform_block;
import render_target;
import light;
import texture;
import ui;

final class Renderer
{
    bool show_wireframe = false;
    int render_mode = 1;

    private Program sky, shadow, gbuffer, composition;
    private UniformBlock frame, object, camera_view, composition_pass;
    private DirectionalLight sun;
    private UIRect fps_bg;
    private TextLine fps_text;
    private UIGraph fps_graph;

    private RenderTarget shadow_map;
    private RenderTarget g_position, g_normal, g_albedo_roughness, g_metallic;
    private Framebuffer screen, shadow_fb, gbuffer_fb;

    private SkyboxTexture hdr_texture;
    private GLuint quad_vao, quad_vbo;
    private StopWatch timer, fps_timer, graph_timer;
    private uint fps_frames = 0;
    private uint graph_frames = 0;

    this(Pipeline pipeline)
    {
        sky = pipeline["SkyPass"];
        shadow = pipeline["ShadowPass"];
        gbuffer = pipeline["GBufferPass<PBRMaterial>"];
        composition = pipeline["CompositionPass<DirectionalLight>"];

        frame = pipeline.block("FrameData");
        object = pipeline.block("ObjectData");
        object.set("model", MakeMatrix4Identity());
        object.upload();

        camera_view = pipeline.block("ViewData");
        composition_pass = pipeline.block(composition.buffers["pass"].type);

        sun = new DirectionalLight(pipeline,
            -vec3(0.0252, 0.6687, -0.7431).Normalize(),
            vec3(0.94, 0.94, 0.73) * 8.0f);

        shadow_map = new RenderTarget(shadow.outputs["shadow"].format, 4096, 4096);
        g_position = new RenderTarget(gbuffer.outputs["position"].format, 1920, 1080);
        g_normal = new RenderTarget(gbuffer.outputs["normal"].format, 1920, 1080);
        g_albedo_roughness = new RenderTarget(gbuffer.outputs["albedoRoughness"].format, 1920, 1080);
        g_metallic = new RenderTarget(gbuffer.outputs["metallic"].format, 1920, 1080);

        screen = new Framebuffer(1920, 1080);
        shadow_fb = new Framebuffer(shadow, ["shadow": shadow_map], true);
        gbuffer_fb = new Framebuffer(gbuffer, [
            "position": g_position,
            "normal": g_normal,
            "albedoRoughness": g_albedo_roughness,
            "metallic": g_metallic,
        ], true);

        hdr_texture = new SkyboxTexture("./media/hdr/citrus_orchard_road_puresky.jpg");

        fps_text = new TextLine(pipeline, "FPS: --", vec2(0.02f, 0.935f), 0.04f, vec4(1.0f, 1.0f, 1.0f, 1.0f));
        vec2 fps_pad = vec2(0.01f, 0.01f);
        fps_bg = new UIRect(pipeline, fps_text.tl - fps_pad, fps_text.br + fps_pad, vec4(0.0f, 0.0f, 0.0f, 0.6f));
        fps_graph = new UIGraph(pipeline, vec2(0.01f, 0.815f), vec2(0.21f, 0.915f));

        float[6] quad = [-1, -1, 3, -1, -1, 3];
        glCreateBuffers(1, &quad_vbo);
        glNamedBufferStorage(quad_vbo, quad.sizeof, quad.ptr, 0);
        glCreateVertexArrays(1, &quad_vao);
        glVertexArrayVertexBuffer(quad_vao, 0, quad_vbo, 0, 2 * float.sizeof);
        glEnableVertexArrayAttrib(quad_vao, 0);
        glVertexArrayAttribFormat(quad_vao, 0, 2, GL_FLOAT, GL_FALSE, 0);
        glVertexArrayAttribBinding(quad_vao, 0, 0);

        timer = StopWatch(AutoStart.yes);
        fps_timer = StopWatch(AutoStart.yes);
        graph_timer = StopWatch(AutoStart.yes);
    }

    public void resize(int width, int height)
    {
        if (width > 0 && height > 0)
        {
            screen.width = width;
            screen.height = height;
        }
    }

    public void render(ObjScene scene)
    {
        auto camera = scene.camera;
        camera.update(1.0f / 60.0f);

        frame.set("time", timer.peek.total!"msecs" / 1000.0f);
        frame.upload();

        mat4 view = camera.get_view_matrix();
        camera_view.set("view", view);
        camera_view.set("viewProj", camera.get_projection_matrix() * view);
        camera_view.set("position", camera.position);
        camera_view.upload();

        composition_pass.set("mode", render_mode);
        composition_pass.upload();

        // Skybox pass
        screen.bind(true);
        glDisable(GL_DEPTH_TEST);
        use(sky, camera_view);
        sky.bindTexture("pass.hdri", hdr_texture.textureID);
        draw_fullscreen();

        // Shadow pass
        shadow_fb.bind(true);
        glEnable(GL_DEPTH_TEST);
        use(shadow, sun.shadow_view);
        draw_objects(shadow, scene);
        glFlush();

        // Geometry pass
        gbuffer_fb.bind(true);
        glPolygonMode(GL_FRONT_AND_BACK, show_wireframe ? GL_LINE : GL_FILL);
        use(gbuffer, camera_view);
        draw_objects(gbuffer, scene);
        glFlush();

        // Lighting pass
        glPolygonMode(GL_FRONT_AND_BACK, GL_FILL);
        screen.bind(false);
        glDisable(GL_DEPTH_TEST);
        use(composition, camera_view);
        composition.bind("pass", composition_pass);
        composition.bind("light", sun.block);
        composition.bindTexture("pass.position", g_position.texture);
        composition.bindTexture("pass.normal", g_normal.texture);
        composition.bindTexture("pass.albedoRoughness", g_albedo_roughness.texture);
        composition.bindTexture("pass.metallic", g_metallic.texture);
        composition.bindTexture("pass.shadow", shadow_map.texture);
        composition.bindTexture("pass.hdri", hdr_texture.textureID);
        draw_fullscreen();

        fps_frames++;
        long elapsed_ms = fps_timer.peek.total!"msecs";
        if (elapsed_ms >= 250)
        {
            float fps = fps_frames * 1000.0f / elapsed_ms;
            fps_text.set_text(format("FPS: %.0f", fps));
            vec2 fps_pad = vec2(0.01f, 0.01f);
            fps_bg.set_bounds(fps_text.tl - fps_pad, fps_text.br + fps_pad);
            fps_frames = 0;
            fps_timer.reset();
        }

        graph_frames++;
        long graph_ms = graph_timer.peek.total!"msecs";
        if (graph_ms >= 50)
        {
            fps_graph.push(graph_frames * 1000.0f / graph_ms);
            graph_frames = 0;
            graph_timer.reset();
        }

        draw_ui(fps_bg);
        draw_ui(fps_text);
        draw_ui(fps_graph);
    }

    private void draw_ui(UIElement element)
    {
        use(element.get_program(), camera_view);
        element.bind();
        draw_fullscreen();
    }

    private void use(Program program, UniformBlock view)
    {
        program.use();
        program.bind("frame", frame);
        program.bind("view", view);
        program.bind("object", object);
    }

    private void draw_objects(Program program, ObjScene scene)
    {
        bool takes_material = scene.materials.byValue.any!(m => program.role_of(m.block.type) !is null);
        foreach (mesh; scene.meshes)
        {
            auto material = mesh.material_name in scene.materials;
            if (takes_material)
            {
                if (material is null || program.role_of(material.block.type) is null)
                    continue;
                material.bind(program);
            }
            mesh.render();
        }
    }

    private void draw_fullscreen()
    {
        glBindVertexArray(quad_vao);
        glDrawArrays(GL_TRIANGLES, 0, 3);
    }
}
