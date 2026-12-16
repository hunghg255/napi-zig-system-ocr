// stb_image (public domain / MIT, https://github.com/nothings/stb), the
// decoder the Tesseract backend uses for PNG, JPEG, BMP and GIF input.
#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_STDIO
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_ONLY_BMP
#define STBI_ONLY_GIF
#define STBI_NO_LINEAR
#define STBI_NO_HDR
// Refuse absurd sizes before allocating: 30000 x 30000 is a 300 dpi page
// 2.5 m long.
#define STBI_MAX_DIMENSIONS 30000
#include "stb_image.h"
