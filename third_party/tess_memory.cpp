// Tesseract initialized from models held in memory (registered from Zig,
// src/tesseract.zig: loadModel): Tesseract asks its FileReader for
// "<datapath>/<name>.traineddata" and gets a copy of the bytes.
#include <tesseract/baseapi.h>

#include <cstddef>
#include <vector>

extern "C" const unsigned char *sysocr_model_bytes(const char *path, size_t *len);

static bool read_model(const char *filename, std::vector<char> *data) {
  size_t len = 0;
  const unsigned char *bytes = sysocr_model_bytes(filename, &len);
  if (bytes == nullptr) return false;
  data->assign(bytes, bytes + len);
  return true;
}

extern "C" int sysocr_tess_init_memory(tesseract::TessBaseAPI *api, const char *languages) {
  // data_size 0: the first argument is the datapath the reader is asked for.
  return api->Init("/system-ocr-models/", 0, languages, tesseract::OEM_LSTM_ONLY, nullptr, 0, nullptr, nullptr,
                   false, read_model);
}
