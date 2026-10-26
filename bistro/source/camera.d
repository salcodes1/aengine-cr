module camera;

import bindbc.sdl;
import mat;
import vec;
import std.math : tan, PI;
import std.math : cos, sin;

class Camera
{
    vec3 position;
    float yaw;
    float pitch;

    float fovy = 80.0f * PI / 180.0f;
    float aspect = 1920.0f / 1080.0f;
    float near_plane = 0.1f;
    float far_plane = 50_000.0f;

    private float SPEED_NORMAL = 2.0f;
    private float SPEED_FAST = 10.0f;
    private float SENSITIVITY = 0.002f;

    this()
    {
        position = vec3(15, 2, 0);
        yaw = 0.0f;
        pitch = 0.0f;
    }

    void update(float dt)
    {
        const bool* keys = SDL_GetKeyboardState(cast(int*) null);

        float speed = keys[SDL_SCANCODE_LSHIFT] ? SPEED_FAST : SPEED_NORMAL;

        vec3 forward = this.forward();
        vec3 right = this.right();

        if (keys[SDL_SCANCODE_W])
            position = position + forward * (speed * dt);
        if (keys[SDL_SCANCODE_S])
            position = position - forward * (speed * dt);
        if (keys[SDL_SCANCODE_D])
            position = position + right * (speed * dt);
        if (keys[SDL_SCANCODE_A])
            position = position - right * (speed * dt);
        if (keys[SDL_SCANCODE_E])
            position.y += speed * dt;
        if (keys[SDL_SCANCODE_Q])
            position.y -= speed * dt;
    }

    void mouse_motion(float dx, float dy)
    {
        yaw += dx * SENSITIVITY;
        pitch -= dy * SENSITIVITY;

        const float MAX_PITCH = PI / 2.0f - 0.01f;

        if (pitch > MAX_PITCH)
            pitch = MAX_PITCH;
        else if (pitch < -MAX_PITCH)
            pitch = -MAX_PITCH;
    }

    mat4 get_view_matrix()
    {
        vec3 f = forward();
        vec3 r = right();
        vec3 u = f.Cross(r).Normalize();

        return mat4(
            r.x, r.y, r.z, -r.Dot(position),
            u.x, u.y, u.z, -u.Dot(position),
            -f.x, -f.y, -f.z, f.Dot(position),
            0, 0, 0, 1
        );
    }

    mat4 get_projection_matrix()
    {
        return MakeMatrix4Perspective(fovy, aspect, near_plane, far_plane);
    }

    vec3 forward()
    {

        return vec3(
            cos(pitch) * sin(yaw),
            sin(pitch),
            cos(pitch) * cos(yaw)
        ).Normalize();
    }

    vec3 right()
    {
        return vec3(cos(yaw), 0, -sin(yaw)).Normalize();
    }
}
