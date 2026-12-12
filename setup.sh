#!/bin/zsh
set -eu
cd "${0:A:h}"
dest=Transcribe.app/Contents
res="$dest/Resources"
cache=.build/downloads
mkdir -p "$cache" "$dest/Frameworks" "$res" include/sherpa-onnx/c-api
fetch() {
  local url=$1 file=$2 hash=$3
  if [[ ! -f "$file" ]]; then
    curl -fLsS --retry 3 "$url" -o "$file.part"
    echo "$hash  $file.part" | shasum -a 256 -c -
    mv "$file.part" "$file"
  else
    echo "$hash  $file" | shasum -a 256 -c -
  fi
}
python3 -m pip download --only-binary=:all: --no-deps --dest "$cache" sherpa-onnx-core==2.0.4
wheel="$cache/sherpa_onnx_core-2.0.4-py3-none-macosx_11_0_arm64.whl"
unzip -p "$wheel" sherpa_onnx/include/sherpa-onnx/c-api/c-api.h > include/sherpa-onnx/c-api/c-api.h
for lib in libonnxruntime libsherpa-onnx-c-api; do
  unzip -p "$wheel" "sherpa_onnx/lib/$lib.dylib" > "$dest/Frameworks/$lib.dylib"
done
base=https://github.com/k2-fsa/sherpa-onnx/releases/download
seg=sherpa-onnx-pyannote-segmentation-3-0
fetch "$base/speaker-segmentation-models/$seg.tar.bz2" "$cache/seg.tar.bz2" 24615ee884c897d9d2ba09bb4d30da6bb1b15e685065962db5b02e76e4996488
tar -xjf "$cache/seg.tar.bz2" -C "$res" --strip-components 1 "$seg/model.onnx" "$seg/LICENSE"
fetch "$base/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx" "$res/voice.onnx" f1ee61be04000b50392a63442e5dd9feaea7e81dddd494d3647cf1c3d88a1498
base=https://huggingface.co/ggerganov/whisper.cpp/resolve/main
fetch "$base/ggml-base.bin" "$res/ggml-base.bin" 60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe
fetch "$base/ggml-small.bin" "$res/ggml-small.bin" 1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b
fetch "$base/ggml-large-v3-q5_0.bin" "$res/ggml-large-v3-q5_0.bin" d75795ecff3f83b5faa89d1900604ad8c780abd5739fae406de19f23ecd98ad1
./build.sh
