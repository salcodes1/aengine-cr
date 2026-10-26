module light;

import linear;

import pipeline;
import uniform_block;

class DirectionalLight
{
    UniformBlock block;
    UniformBlock shadow_view;

    this(Pipeline pipeline, vec3 direction, vec3 color)
    {
        vec3 target = vec3(0, 0, 0);
        vec3 light_pos = target - direction * 30.0f;

        vec3 f = (target - light_pos).Normalize();
        vec3 r = vec3(0, 1, 0).Cross(f).Normalize();
        vec3 u = f.Cross(r).Normalize();

        mat4 view = mat4(
            r.x, r.y, r.z, -r.Dot(light_pos),
            u.x, u.y, u.z, -u.Dot(light_pos),
            -f.x, -f.y, -f.z, f.Dot(light_pos),
            0, 0, 0, 1
        );

        // make proj big enough to encompass the scene!!
        float l = -80.0f, r2 = 80.0f;
        float b = -80.0f, t = 80.0f;
        float n = 1.0f, fa = 200.0f;

        mat4 proj = mat4(
            2 / (r2 - l), 0, 0, -(r2 + l) / (r2 - l),
            0, 2 / (t - b), 0, -(t + b) / (t - b),
            0, 0, -2 / (fa - n), -(fa + n) / (fa - n),
            0, 0, 0, 1
        );

        block = pipeline.block("DirectionalLight");
        block.set("view.view", view);
        block.set("view.viewProj", proj * view);
        block.set("view.position", light_pos);
        block.set("direction", direction);
        block.set("color", color);
        block.upload();

        shadow_view = pipeline.block("ViewData");
        shadow_view.set("view", view);
        shadow_view.set("viewProj", proj * view);
        shadow_view.set("position", light_pos);
        shadow_view.upload();
    }
}
