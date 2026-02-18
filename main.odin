package main

import gl "vendor:OpenGL"
import "vendor:glfw"
import "core:fmt"
import "core:os"
import mglsl "core:math/linalg/glsl"

framebuffer_size_callback :: proc "c" (window: glfw.WindowHandle, width: i32, height: i32) {
	gl.Viewport(0, 0, width, height)
	w = width
	h = height
}

scroll_callback :: proc "c" (window: glfw.WindowHandle, xoff: f64, yoff: f64) {
	fov -= f32(yoff)
	if fov < 1.0 {
		fov = 1.0
	}
	if fov > 90.0 {
		fov = 90.0
	}
}

mouse_callback :: proc "c" (window: glfw.WindowHandle, _xpos: f64, _ypos: f64) {
	xpos := f32(_xpos)
	ypos := f32(_ypos)
	if first_mouse {
		last_x = xpos
		last_y = ypos
		first_mouse = false
	}
	xoffset : f32 = xpos - last_x
	yoffset : f32 = last_y - ypos
	last_x = xpos
	last_y = ypos
	sensitivity : f32 = 0.1
	xoffset *= sensitivity
	yoffset *= sensitivity
	yaw += xoffset
	pitch -= yoffset 
	if pitch > 89.0 {
		pitch = 89.0
	}
	if pitch < -89.0 {
		pitch = -89.0
	}
	direction : mglsl.vec3
	direction.x = mglsl.cos_f32(mglsl.radians_f32(yaw)) * mglsl.cos_f32(mglsl.radians_f32(pitch))
	direction.y = mglsl.sin_f32(mglsl.radians_f32(pitch))
	direction.z = mglsl.sin_f32(mglsl.radians_f32(yaw)) * mglsl.cos_f32(mglsl.radians_f32(pitch))
	cam_front = mglsl.normalize(direction)
}

process_input :: proc(window: glfw.WindowHandle) {
	if glfw.GetKey(window, glfw.KEY_ESCAPE) == glfw.PRESS {
		glfw.SetWindowShouldClose(window, true)
	}
	cam_speed : f32 = 2.5 * dt
	if glfw.GetKey(window, glfw.KEY_W) == glfw.PRESS {
		cam_pos -= cam_speed * cam_front
	}
	if glfw.GetKey(window, glfw.KEY_S) == glfw.PRESS {
		cam_pos += cam_speed * cam_front
	}
	if glfw.GetKey(window, glfw.KEY_A) == glfw.PRESS {
		cam_pos += cam_speed * mglsl.normalize(mglsl.cross(cam_front, cam_up))
	}
	if glfw.GetKey(window, glfw.KEY_D) == glfw.PRESS {
		cam_pos -= cam_speed * mglsl.normalize(mglsl.cross(cam_front, cam_up))
	}
		
}

vertex_shader_source: cstring =
`#version 420 core
layout (location = 0) in vec3 aPos;

out vec3 pixel_pos;

void main()
{
	pixel_pos = aPos;
	gl_Position = vec4(aPos, 1.0);
}`

fragment_shader_source: cstring =
`#version 420 core
in vec3 pixel_pos;
out vec4 FragColor;
// CONSTS
vec3 pos_sphere = vec3(1.0, 0.0, 0.0);
float r_sphere = 1.0;
float sin_factor = 1.0;
float s_dist = 0.0001; // sample dist
float max_dist = 100.0;
float hit_dist = 0.001;
vec4 sky_color = vec4(0.6, 0.6, 0.6, 1.0); // not hit

float sdSphere(vec3 p, float r) {
	return length(p) - r;
}

float sdBox( vec3 p, vec3 b ) {
  vec3 q = abs(p) - b;
  return length(max(q,0.0)) + min(max(q.x,max(q.y,q.z)),0.0);
}

float sdRoundBox( vec3 p, vec3 b, float r )
{
  vec3 q = abs(p) - b + r;
  return length(max(q,0.0)) + min(max(q.x,max(q.y,q.z)),0.0) - r;
}

float sdBoxFrame( vec3 p, vec3 b, float e ) {
       p = abs(p  )-b;
  vec3 q = abs(p+e)-e;
  return min(min(
      length(max(vec3(p.x,q.y,q.z),0.0))+min(max(p.x,max(q.y,q.z)),0.0),
      length(max(vec3(q.x,p.y,q.z),0.0))+min(max(q.x,max(p.y,q.z)),0.0)),
      length(max(vec3(q.x,q.y,p.z),0.0))+min(max(q.x,max(q.y,p.z)),0.0));
}

float sdTorus( vec3 p, vec2 t )
{
  vec2 q = vec2(length(p.xz)-t.x,p.y);
  return length(q)-t.y;
}

 float de ( vec3 p ) {
    p = mod( p, 2.0f ) - 1.0f;
    p = abs( p ) - 1.0f;
    if ( p.x < p.z ) p.xz = p.zx;
    if ( p.y < p.z ) p.yz = p.zy;
    if ( p.x < p.y ) p.xy = p.yx;
    float s = 1.0f;
    for ( int i = 0; i < 10; i++ ) {
      float r2 = 2.0f / clamp( dot( p, p ), 0.1f, 1.0f );
      p = abs( p ) * r2 - vec3( 0.6f, 0.6f, 3.5f );
      s *= r2;
    }
    return length( p ) / s;
  }

float sdwrapper(vec3 pos, vec3 pos_sdf, float r) {
	//return sdSphere(pos_sdf - pos, r);
	//return sdBoxFrame(pos_sdf - pos, vec3(1.0, 2.0, 1.0), 0.1);
	return de(pos);
}

uniform vec3 norm_dir; // towards the screen from the cam_pos
uniform vec3 norm_up;
uniform vec3 norm_right;
uniform float dist_pos_screen; // distance from the camera pos to the screen
uniform float aspect_ratio;
uniform float fov;
uniform vec3 cam_pos;

vec4 color_normal(vec3 derivative, float hit) {
	return hit * vec4(derivative, 1.0) + (1.0 - hit) * sky_color;
}

// quadratic rationnal
float inv_smoothstep( float x )
{
  return (x-sqrt(x*(1.0-x)))/(2.0*x-1.0);
}

vec4 color_hori_grad(vec3 derivative, float hit) {
	//float val = inv_smoothstep(derivative.z);
	float val = (derivative.y + derivative.x)/2.0;
	//val = val > 0.9 ? 1.0 : val;
	return hit * vec4(val, val, val, 1.0) + (1.0 - hit) * sky_color;
}

void main()
{
	// world

	// get vector from cam pos to world screen
	vec3 screen_center = norm_dir * dist_pos_screen; // from cam_pos
	float screen_size = sin(fov) * dist_pos_screen;
	vec3 ray_dir = screen_center + (pixel_pos.x * screen_size * aspect_ratio) * norm_right +  (pixel_pos.y * screen_size) * norm_up;
	vec3 pos = ray_dir + cam_pos;
	vec3 unit_ray_dir = normalize(ray_dir);
	float fact = 1.0;
	for (int i = 0; i < 50 && fact < max_dist && fact >= hit_dist / 2; i++) {
		fact = abs(sdwrapper(pos, pos_sphere, r_sphere));
		pos += fact * unit_ray_dir;
	}
	float hit = abs(sdwrapper(pos, pos_sphere, r_sphere)) < hit_dist ? 1.0 : 0.0;
	vec3 smple = vec3(sdwrapper(pos, pos_sphere, r_sphere));
	vec3 other_sample = vec3(sdwrapper(pos + s_dist * norm_right, pos_sphere, r_sphere), sdwrapper(pos + s_dist * norm_up, pos_sphere, r_sphere), sdwrapper(pos + s_dist * norm_dir, pos_sphere, r_sphere));
	vec3 derivative = (smple - other_sample)/s_dist.x;
	//FragColor = vec4((sin(length(pos)*sin_factor) + 1.0)/2.0, 1.0, 1.0, 1.0);
	FragColor = color_hori_grad(derivative, hit);
}`

cam_pos : mglsl.vec3 = {0.0, 0.0, -5.0}
cam_front : mglsl.vec3 = {0.0, 0.0, -1.0}
cam_up : mglsl.vec3 = {0.0, 1.0, 0.0}

screen_dist : f32 = 0.1 // distance from cam_pos to the world screen
w : i32 = 800
h : i32 = 600

dt : f32
last_frame : f32
last_x : f32
last_y : f32
yaw : f32 = -90.0
pitch : f32 
fov: f32 = 45.0
first_mouse := true

main :: proc() {
	glfw.Init()
	glfw.WindowHint(glfw.CONTEXT_VERSION_MAJOR, 4)
	glfw.WindowHint(glfw.CONTEXT_VERSION_MINOR, 6)
	glfw.WindowHint(glfw.OPENGL_PROFILE, glfw.OPENGL_CORE_PROFILE)

	window : glfw.WindowHandle = glfw.CreateWindow(w, h, "LearnOpenGL", nil, nil)
	if (window == nil) {
		fmt.println("Failed to create GLFW window")
		glfw.Terminate()
		os.exit(-1)
	}
	glfw.MakeContextCurrent(window)
	glfw.SetInputMode(window, glfw.CURSOR, glfw.CURSOR_DISABLED)
	glfw.SetCursorPosCallback(window, mouse_callback)	
	glfw.SetScrollCallback(window, scroll_callback)

	gl.load_up_to(4, 6, glfw.gl_set_proc_address)

	gl.Viewport(0, 0, w, h)

	glfw.SetFramebufferSizeCallback(window, framebuffer_size_callback)

	vertex_shader := gl.CreateShader(gl.VERTEX_SHADER)
	gl.ShaderSource(vertex_shader, 1, &vertex_shader_source, nil)
	gl.CompileShader(vertex_shader)
	success: i32
	info_log : [512]u8
	gl.GetShaderiv(vertex_shader, gl.COMPILE_STATUS, &success);
	if success == 0 {
		gl.GetShaderInfoLog(vertex_shader, len(info_log), nil, raw_data(&info_log))
		fmt.eprintln("Vertex Shader did not compile ", string(info_log[:]))
		os.exit(-1)
	}

	fragment_shader := gl.CreateShader(gl.FRAGMENT_SHADER)
	gl.ShaderSource(fragment_shader, 1, &fragment_shader_source, nil)
	gl.CompileShader(fragment_shader)
	gl.GetShaderiv(fragment_shader, gl.COMPILE_STATUS, &success);
	if success == 0 {
		gl.GetShaderInfoLog(fragment_shader, len(info_log), nil, raw_data(&info_log))
		fmt.eprintln("Fragment Shader did not compile ", string(info_log[:]))
		os.exit(-1)
	}

	shader_program := gl.CreateProgram()
	gl.AttachShader(shader_program, vertex_shader)
	gl.AttachShader(shader_program, fragment_shader)
	gl.LinkProgram(shader_program)
	gl.GetProgramiv(shader_program, gl.LINK_STATUS, &success);
	if success == 0 {
		gl.GetProgramInfoLog(shader_program, len(info_log), nil, raw_data(&info_log))
		fmt.eprintln("Shaders did not link ", string(info_log[:]))
		os.exit(-1)
	}
	gl.DeleteShader(vertex_shader)
	gl.DeleteShader(fragment_shader)

	vertices := [?]f32{
		// vertex
		-1.0, 1.0, 0.0,
		1.0, 1.0, 0.0,
		1.0, -1.0, 0.0,
		-1.0, -1.0, 0.0,
		-1.0, 1.0, 0.0,
		1.0, -1.0, 0.0
	}
	vao : u32
	gl.GenVertexArrays(1, &vao)
	vbo : u32
	gl.GenBuffers(1, &vbo)// takes a reference to an array of buffers and its size
	
	gl.BindVertexArray(vao) // Use the VAO for the buffer and getting the vertex attrib pointer
	gl.BindBuffer(gl.ARRAY_BUFFER, vbo)
	gl.BufferData(gl.ARRAY_BUFFER, size_of(vertices), raw_data(&vertices), gl.STATIC_DRAW)
	// position attribute: index, vec_size, type, normalized, stride, offset
	gl.VertexAttribPointer(0, 3, gl.FLOAT, gl.FALSE, 3 * size_of(f32), 0) // describes the data, store at index 0
	gl.EnableVertexAttribArray(0) // enables the description of index 0
	
	gl.UseProgram(shader_program) // put this before get uniform location (it cannot find uniforms in the program that is not used)

	norm_dir_loc := gl.GetUniformLocation(shader_program, `norm_dir`)
	if norm_dir_loc == -1 {
		fmt.eprintln("Could not find uniform norm_dir")
		os.exit(-1)
	}	
	norm_up_loc := gl.GetUniformLocation(shader_program, `norm_up`)
	if norm_dir_loc == -1 {
		fmt.eprintln("Could not find uniform norm_up")
		os.exit(-1)
	}	
	norm_right_loc := gl.GetUniformLocation(shader_program, `norm_right`)
	if norm_right_loc == -1 {
		fmt.eprintln("Could not find uniform norm_right")
		os.exit(-1)
	}	
	dist_pos_screen_loc := gl.GetUniformLocation(shader_program, `dist_pos_screen`)
	if dist_pos_screen_loc == -1 {
		fmt.eprintln("Could not find uniform dist_pos_screen")
		os.exit(-1)
	}	
	aspect_ratio_loc := gl.GetUniformLocation(shader_program, `aspect_ratio`)
	if aspect_ratio_loc == -1 {
		fmt.eprintln("Could not find uniform aspect_ratio")
		os.exit(-1)
	}	
	fov_loc := gl.GetUniformLocation(shader_program, `fov`)
	if fov_loc == -1 {
		fmt.eprintln("Could not find uniform fov")
		os.exit(-1)
	}	
	cam_pos_loc := gl.GetUniformLocation(shader_program, `cam_pos`)
	if cam_pos_loc == -1 {
		fmt.eprintln("Could not find uniform cam_pos")
		os.exit(-1)
	}	
	
	for !glfw.WindowShouldClose(window) {
		current_frame := f32(glfw.GetTime())
		dt = current_frame - last_frame
		last_frame = current_frame
		// input
		process_input(window)
		// rendering commands
		gl.ClearColor(0.1, 0.2, 0.3, 1.0)
		gl.Clear(gl.COLOR_BUFFER_BIT)

		gl.UseProgram(shader_program)
		
		aspect_ratio := f32(w)/f32(h)
		
		norm_rev_cam_f := mglsl.normalize(cam_front) * -1.0
		norm_cam_up := mglsl.normalize(cam_up)
		norm_cam_right := mglsl.normalize(mglsl.cross(norm_rev_cam_f, cam_up))
		norm_cam_up = mglsl.normalize(mglsl.cross(norm_cam_right, norm_rev_cam_f))
		gl.Uniform3f(norm_dir_loc, norm_rev_cam_f.x, norm_rev_cam_f.y, norm_rev_cam_f.z)
		gl.Uniform3f(norm_up_loc, norm_cam_up.x, norm_cam_up.y, norm_cam_up.z)
		gl.Uniform3f(norm_right_loc, norm_cam_right.x, norm_cam_right.y, norm_cam_right.z)
		gl.Uniform1f(dist_pos_screen_loc, screen_dist)
		gl.Uniform1f(aspect_ratio_loc, aspect_ratio)
		gl.Uniform1f(fov_loc, mglsl.radians_f32(fov))
		gl.Uniform3f(cam_pos_loc, cam_pos.x, cam_pos.y, cam_pos.z)

		gl.BindVertexArray(vao)
		gl.DrawArrays(gl.TRIANGLES, 0, 6)
	
		//gl.BindVertexArray(0)
		// check and call events and swap the buffer
		glfw.SwapBuffers(window)
		glfw.PollEvents()
	}

	gl.DeleteVertexArrays(1, &vao)
	gl.DeleteBuffers(1, &vbo)
	glfw.Terminate()
}
