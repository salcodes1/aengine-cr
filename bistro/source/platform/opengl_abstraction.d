/// The opengl loader for bringing in OpenGL function calls.
module opengl_abstraction;

import std.stdio, std.array;
// Import the dependent package
import bindbc.opengl;

/*
	 Import the sharedlib module for error handling. Assigning an alias ensures the function names do not conflict with
	 other public APIs. This isn't strictly necessary, but the API names are common enough that they could appear in other
	 packages.
 */
import loader = bindbc.loader.sharedlib;

/// Create the OpenGL context before calling this function.
bool LoadOpenGLLib(){
		writeln("-".replicate(45));
		writeln("OpenGL Setup  ".replicate(3));
		writeln("-".replicate(45));
		/*
			 Compare the return value of loadGL with the global `glSupport` constant to determine if the version of GLFW
			 configured at compile time is the version that was loaded.
		 */
		auto ret = loadOpenGL();

		if(ret != glSupport){
				// Log the error info
				foreach(info; loader.errors){
						/*
							 A hypothetical logging function. Note that `info.error` and `info.message` are `const(char)*`, not
							 `string`.
						 */
						writeln(info.error, info.message);
				}

				// Optionally construct a user-friendly error message for the user
				string msg;
				if(ret == GLSupport.noLibrary){
						msg = "This application requires OpenGL.";
				}else if(ret == GLSupport.badLibrary){
						msg = "The version of OpenGL on your system is too low. Please upgrade.";
				}else{
						// GLSupport.noContext
						msg = "This program has encountered a graphics configuration error. Please report it to the developers.";
				}
				// A hypothetical message box function
				writeln(msg);
				return false;
		}

		// Provided some output
		writeln("OpenGL Supported Version:",ret);

		return true;
}

/// Return the OpenGL veresion that was loaded
/// Note: You'll need to setup an OpenGL context with for example SDL prior
///       to checking the version number
void GetOpenGLVersionInfo(){
		import std.conv;
		import std.array;
		writeln("-".replicate(45));
		writeln("Vendor:            ", glGetString(GL_VENDOR).to!string);
		writeln("Renderer:          ", glGetString(GL_RENDERER).to!string);
		writeln("Version:           ", glGetString(GL_VERSION).to!string);
		writeln("Shading language:  ", glGetString(GL_SHADING_LANGUAGE_VERSION).to!string);
		writeln("-".replicate(45));

        GLuint index;
//        const GLubyte* glGetStringi(GL_EXTENSIONS,index);

}

void EnableOpenGLDebugging(){
        // Enable error capture
        glEnable(GL_DEBUG_OUTPUT);
        glEnable(GL_DEBUG_OUTPUT_SYNCHRONOUS);
        glDebugMessageCallback(&message_callback, null);
}


// Note: The 'nothrow' and 'extern(C)' calling convention here is important
extern(C) void message_callback(GLenum source, GLenum type, GLuint id, GLenum severity, GLsizei length, const GLchar* message, const GLvoid* user_param) nothrow
{
	auto src_str = (GLenum source) {
		switch (source)
		{
      case GL_DEBUG_SOURCE_API: return "API";
      case GL_DEBUG_SOURCE_WINDOW_SYSTEM: return "WINDOW SYSTEM";
      case GL_DEBUG_SOURCE_SHADER_COMPILER: return "SHADER COMPILER";
      case GL_DEBUG_SOURCE_THIRD_PARTY: return "THIRD PARTY";
      case GL_DEBUG_SOURCE_APPLICATION: return "APPLICATION";
      case GL_DEBUG_SOURCE_OTHER: return "OTHER";
      default: assert(0);
		}
	};

	auto type_str = (GLenum type) {
		switch (type)
		{
      case GL_DEBUG_TYPE_ERROR: return "ERROR";
      case GL_DEBUG_TYPE_DEPRECATED_BEHAVIOR: return "DEPRECATED_BEHAVIOR";
      case GL_DEBUG_TYPE_UNDEFINED_BEHAVIOR: return "UNDEFINED_BEHAVIOR";
      case GL_DEBUG_TYPE_PORTABILITY: return "PORTABILITY";
      case GL_DEBUG_TYPE_PERFORMANCE: return "PERFORMANCE";
      case GL_DEBUG_TYPE_MARKER: return "MARKER";
      case GL_DEBUG_TYPE_OTHER: return "OTHER";
      default: return "not sure";
		}
	};

	auto severity_str = (GLenum severity) {
		switch (severity) {
      case GL_DEBUG_SEVERITY_NOTIFICATION: return "NOTIFICATION";
      case GL_DEBUG_SEVERITY_LOW: return "LOW";
      case GL_DEBUG_SEVERITY_MEDIUM: return "MEDIUM";
      case GL_DEBUG_SEVERITY_HIGH: return "HIGH";
      default: return "not sure";
		}
	};

  auto result_src = src_str(source);
  auto result_type= type_str(type);
  auto result_severity = severity_str(severity);

  // Provide some basic help 
  debug writeln(`=====REPORT FROM DEBUG CALLBACK========`);
  debug writeln(`Note: Sometimes these are errors, sometimes these are just notifications from the driver`);
  debug writeln(`Note: Notifications are often fine behavior for example, and you can filter/ignore them`);
  debug	writeln(result_src,", ",result_type,", ",result_severity,", id=", id, "\n\tmessage: ", cast(string)message[0..length]);
  debug writeln(`=======================================`);
}
