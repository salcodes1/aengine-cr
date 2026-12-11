import std.stdio;

import obj_scene;
import graphics_window;
import platform;
import pipeline;
import renderer;

void main()
{
	OpenGLWindow window = new OpenGLWindow("Bistro", 4, 6);
	Pipeline pipeline = new Pipeline("./media/pipeline.json");
	Renderer renderer = new Renderer(pipeline);

	SDL_SetWindowRelativeMouseMode(window.mWindow, 1);
	auto scene = new ObjScene("./media/bistro_scene/bistro.obj", pipeline);
	while(true)
	{
		SDL_Event event;
		while (SDL_PollEvent(&event))
		{
			if (event.type == SDL_EVENT_MOUSE_MOTION)
        		scene.camera.mouse_motion(event.motion.xrel, event.motion.yrel);
			if (event.type == SDL_EVENT_QUIT)
				return;
			if (event.type == SDL_EVENT_KEY_DOWN)
			{
				if (event.key.key == SDLK_TAB) {
					renderer.show_wireframe = !renderer.show_wireframe;
				} else if (event.key.key == SDLK_1) {
					renderer.render_mode = 1;
				} else if (event.key.key == SDLK_2) {
					renderer.render_mode = 2;
				} else if (event.key.key == SDLK_3) {
					renderer.render_mode = 3;
				} else if (event.key.key == SDLK_4) {
					renderer.render_mode = 4;
				} else if (event.key.key == SDLK_5) {
					renderer.render_mode = 5;
				} else if (event.key.key == SDLK_6) {
					renderer.render_mode = 6;
				}
			}
		}

		int w, h;
		SDL_GetWindowSizeInPixels(window.mWindow, &w, &h);
		renderer.resize(w, h);

		renderer.render(scene);
		SDL_GL_SwapWindow(window.mWindow);
	}
}
