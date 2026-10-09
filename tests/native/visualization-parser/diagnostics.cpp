#include <HLSLParser.h>
#include <HLSLTokenizer.h>
#include <GLSLGenerator.h>
#include <cstring>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>

namespace {
void Require(bool condition, const char* reason) {
  if (!condition) throw std::runtime_error(reason);
}
void Tests() {
  const char* text = "float example;";
  M4::HLSLTokenizer tokenizer("fixture", text, std::strlen(text));
  Require(std::strlen(tokenizer.GetErrorMessage()) == 0, "Tokenizer starts clean");
  tokenizer.Error("first error %d", 7);
  tokenizer.Error("second error");
  Require(std::string(tokenizer.GetErrorMessage()) == "first error 7", "First error is retained");
  Require(tokenizer.GetErrorLine() == 1, "First error line is retained");

  M4::Allocator allocator;
  M4::HLSLTree tree(&allocator);
  M4::HLSLParser parser(&allocator, &tree);
  const char* invalid = "\nfloat broken = missing_symbol;\n";
  Require(!parser.Parse("invalid.hlsl", invalid, std::strlen(invalid)), "Invalid shader stays rejected");
  Require(std::string(parser.GetErrorMessage()).find("missing_symbol") != std::string::npos,
          "Parser exposes the undeclared symbol");
  Require(parser.GetErrorLine() == 2, "Parser exposes the source line");
  const char* valid = "float valid = 1;";
  Require(parser.Parse("valid.hlsl", valid, std::strlen(valid)), "Valid shader stays accepted");
  Require(std::strlen(parser.GetErrorMessage()) == 0 && parser.GetErrorLine() == 0,
          "Next parse clears stale diagnostics");
  std::cout << "PASS: tokenizer first error, parser symbol/line, strict rejection, diagnostic reset\n";
}
}

int main(int argc, char** argv) {
  try {
    if (argc == 1) { Tests(); return 0; }
    std::string source(std::istreambuf_iterator<char>(std::cin), {});
    M4::Allocator allocator;
    M4::HLSLTree tree(&allocator);
    M4::HLSLParser parser(&allocator, &tree);
    std::string processed;
    if (!parser.ApplyPreprocessor("diagnostic.hlsl", source.data(), source.size(), processed) ||
        !parser.Parse("diagnostic.hlsl", processed.data(), processed.size())) {
      std::cout << "FAIL line " << parser.GetErrorLine() << ": " << parser.GetErrorMessage() << '\n';
      return 2;
    }
    if (std::string(argv[1]) == "--glsl") {
      M4::GLSLGenerator generator;
      if (!generator.Generate(&tree, M4::GLSLGenerator::Target_FragmentShader,
              M4::GLSLGenerator::Version_330, "PS",
              M4::GLSLGenerator::Options(M4::GLSLGenerator::Flag_AlternateNanPropagation))) {
        std::cerr << "FAIL: GLSL generation\n";
        return 3;
      }
      std::cout << generator.GetResult();
      return 0;
    }
    std::cout << "PASS: HLSL parsed\n";
    return 0;
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
  }
}
