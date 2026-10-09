#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <GL/glew.h>
#include <projectM-4/projectM.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
void Require(bool condition, const std::string& message) {
  if (!condition) throw std::runtime_error(message);
}

struct Context {
  HWND window{};
  HDC dc{};
  HGLRC gl{};
  ~Context() {
    wglMakeCurrent(nullptr, nullptr);
    if (gl) wglDeleteContext(gl);
    if (dc) ReleaseDC(window, dc);
    if (window) DestroyWindow(window);
  }
  void Create() {
    WNDCLASSW klass{};
    klass.style = CS_OWNDC;
    klass.lpfnWndProc = DefWindowProcW;
    klass.hInstance = GetModuleHandleW(nullptr);
    klass.lpszClassName = L"CrossAmpRandomSamplerRegression";
    Require(RegisterClassW(&klass) != 0, "Window registration failed");
    window = CreateWindowW(klass.lpszClassName, L"", WS_OVERLAPPEDWINDOW,
                           0, 0, 64, 64, nullptr, nullptr, klass.hInstance, nullptr);
    Require(window != nullptr, "Hidden WGL window creation failed");
    dc = GetDC(window);
    PIXELFORMATDESCRIPTOR format{};
    format.nSize = sizeof(format);
    format.nVersion = 1;
    format.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    format.iPixelType = PFD_TYPE_RGBA;
    format.cColorBits = 32;
    format.cDepthBits = 24;
    int index = ChoosePixelFormat(dc, &format);
    Require(index && SetPixelFormat(dc, index, &format), "Pixel format failed");
    gl = wglCreateContext(dc);
    Require(gl && wglMakeCurrent(dc, gl), "WGL context activation failed");
    using CreateContext = HGLRC(WINAPI *)(HDC, HGLRC, const int*);
    auto create = reinterpret_cast<CreateContext>(wglGetProcAddress("wglCreateContextAttribsARB"));
    Require(create != nullptr, "OpenGL 3.3 context creation is unavailable");
    int attributes[]{0x2091, 3, 0x2092, 3, 0x9126, 1, 0};
    auto modern = create(dc, nullptr, attributes);
    Require(modern && wglMakeCurrent(dc, modern), "OpenGL 3.3 context activation failed");
    wglDeleteContext(gl);
    gl = modern;
    glewExperimental = GL_TRUE;
    Require(glewInit() == GLEW_OK && GLEW_VERSION_3_3, "Shared GLEW initialization failed");
    auto error = glGetError();
    Require(error == GL_NO_ERROR || error == GL_INVALID_ENUM, "Unexpected GLEW startup GL error");
    Require(glGetError() == GL_NO_ERROR, "Unexpected pending startup GL error");
  }
};

struct Engine {
  projectm_handle handle{};
  std::string error;
  ~Engine() { if (handle) projectm_destroy(handle); }
  void Create(const std::filesystem::path& pool) {
    handle = projectm_create();
    Require(handle != nullptr, "projectM creation failed");
    projectm_set_window_size(handle, 32, 32);
    projectm_set_mesh_size(handle, 8, 8);
    projectm_set_preset_locked(handle, true);
    projectm_set_preset_switch_failed_event_callback(handle,
        [](const char*, const char* message, void* owner) {
          static_cast<Engine*>(owner)->error = message ? message : "Unknown preset error";
        }, this);
    auto text = pool.string();
    const char* paths[]{text.c_str()};
    projectm_set_texture_search_paths(handle, paths, 1);
  }
};

std::string Preset(const std::string& warpSampler, const std::string& compSampler,
                   const std::string& sizeName = "rand00") {
  return "MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=4\nPSVERSION_COMP=4\n[preset00]\n"
      "warp_1=`shader_body\nwarp_2=`{\nwarp_3=`ret=tex2D(sampler_" + warpSampler + ",uv).rgb;\nwarp_4=`}\n"
      "comp_1=`shader_body\ncomp_2=`{\ncomp_3=`ret=tex2D(sampler_" + compSampler +
      ",uv).rgb * min(1.0,texsize_" + sizeName + ".x);\ncomp_4=`}\n";
}

void Check(const std::filesystem::path& pool, const std::string& preset,
           const std::string& label, bool valid, bool expectMagenta = false) {
  Engine engine;
  engine.Create(pool);
  projectm_load_preset_data(engine.handle, preset.c_str(), false);
  if (!valid) {
    Require(!engine.error.empty(), label + ": shader unexpectedly accepted");
    Require(engine.error.find("HLSL parsing failed") != std::string::npos,
            label + ": missing strict parser failure diagnostic: " + engine.error);
    std::cout << "PASS: " << label << " stays rejected\n";
    return;
  }
  Require(engine.error.empty(), label + ": " + engine.error.substr(0, 400));
  std::vector<unsigned char> pixels(32 * 32 * 4);
  for (int frame = 0; frame < 3; ++frame) projectm_opengl_render_frame(engine.handle);
  // projectM restores the draw target but leaves an intermediate read FBO bound.
  // Read the final composite output rather than a warp/feedback texture.
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  glReadBuffer(GL_BACK);
  glReadPixels(0, 0, 32, 32, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
  Require(glGetError() == GL_NO_ERROR, label + ": OpenGL render/readback error");
  bool colored = false;
  for (size_t i = 0; i < pixels.size(); i += 4)
    colored = colored || pixels[i] || pixels[i + 1] || pixels[i + 2];
  Require(colored, label + ": rendered output is black");
  if (expectMagenta) {
    const size_t center = (16 * 32 + 16) * 4;
    Require(pixels[center] >= 250 && pixels[center + 1] <= 2 && pixels[center + 2] >= 250,
            label + ": Boolean true/false conversion did not render numeric one/zero: " +
                std::to_string(pixels[center]) + "," + std::to_string(pixels[center + 1]) + "," +
                std::to_string(pixels[center + 2]));
  }
  std::cout << "PASS: " << label << " renders across warp/composite\n";
}
}

int main(int argc, char** argv) {
  try {
    Require(argc == 2 || argc == 3, "Pass an ignored output directory for the generated PNG fixture");
    std::filesystem::path root(argv[1]);
    auto pool = root / "textures";
    auto empty = root / "empty";
    std::filesystem::create_directories(pool);
    std::filesystem::create_directories(empty);
    // Original 2x2 RGBA color fixture encoded as PNG; no external asset is used.
    const unsigned char png[]{0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a,0x00,0x00,0x00,0x0d,0x49,0x48,0x44,0x52,0x00,0x00,0x00,0x02,0x00,0x00,0x00,0x02,0x08,0x06,0x00,0x00,0x00,0x72,0xb6,0x0d,0x24,0x00,0x00,0x00,0x17,0x49,0x44,0x41,0x54,0x78,0x9c,0x63,0xf8,0xaf,0x21,0xf2,0x5f,0xe4,0xbf,0xc6,0x7f,0x06,0x20,0x0d,0x04,0x22,0xff,0x01,0x50,0x26,0x09,0xc0,0x0c,0xcc,0xec,0x48,0x00,0x00,0x00,0x00,0x49,0x45,0x4e,0x44,0xae,0x42,0x60,0x82};
    std::ofstream image(pool / "fixture.png", std::ios::binary);
    image.write(reinterpret_cast<const char*>(png), sizeof(png));
    image.close();
    Require(image.good(), "Generated PNG write failed");
    Context context;
    context.Create();
    auto compatibility = [&](const std::string& code) {
      return "MILKDROP_PRESET_VERSION=201\nPSVERSION_COMP=4\n[preset00]\n" + code;
    };
    const auto noise = compatibility(
        "comp_1=`float2 noise3(float2 x) {return x;}\n"
        "comp_2=`float noise2(float2 x) {return x.x;}\n"
        "comp_3=`shader_body {ret=float3(noise3(uv),noise2(uv));}\n");
    const auto boolean = compatibility(
        "comp_1=`shader_body {float4 mask=saturate(float4(uv,0.5,1.0)>0.25);\n"
        "comp_2=`ret=float3(saturate(uv.x>0.25),mask.y,mask.z);}\n");
    const auto explicitBoolean = compatibility(
        "comp_1=`shader_body {float2 mask=saturate((bool2)float2(0.0,1.0));\n"
        "comp_2=`ret=float3(saturate((bool)1.0),saturate((bool)0.0)+mask.x,mask.y);}\n");
    if (argc == 3) {
      std::string mode(argv[2]);
      Require(mode == "--noise" || mode == "--bool" || mode == "--explicit-bool",
              "Unknown compatibility regression");
      Check(pool, mode == "--noise" ? noise : mode == "--bool" ? boolean : explicitBoolean,
            mode, true, mode == "--explicit-bool");
      return 0;
    }
    Check(pool, Preset("fc_rand00", "rand00"), "clamped warp/plain composite alias", true);
    Check(pool, Preset("fc_rand00", "pw_rand00"), "clamped warp/point wrapped composite alias", true);
    Check(pool, Preset("fc_rand00_fixture", "rand00_fixture", "rand00_fixture"),
          "qualified prefix and stage alias", true);
    Check(pool, Preset("fc_rand00_missing", "rand00_missing", "rand00_missing"),
          "unmatched qualified prefix", false);
    Check(empty, Preset("fc_rand00", "rand00"), "empty random texture pool", false);
    Check(pool, noise, "user functions matching GLSL noise builtins", true);
    Check(pool, boolean, "scalar/vector Boolean saturate conversion", true);
    Check(pool, explicitBoolean, "explicit scalar/vector Boolean saturate casts", true, true);
    return 0;
  } catch (const std::exception& error) {
    std::cerr << "FAIL: " << error.what() << '\n';
    return 1;
  }
}
