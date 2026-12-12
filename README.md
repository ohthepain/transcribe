# Transcribe

A native macOS app for local audio transcription with Whisper and speaker separation with sherpa-onnx.

## Build on Apple Silicon

Install Xcode or the Command Line Tools and Homebrew. From the repository directory run

```sh
brew install ffmpeg whisper.cpp python
./setup.sh
open Transcribe.app
```

Setup downloads about 1.7 GB of models and the arm64 sherpa-onnx runtime. It uses Python and pip to download the runtime wheel. The app expects FFmpeg and whisper-cli in /opt/homebrew/bin. Run `./build.sh` after source changes.

## Use

Drop recordings onto the window to start with saved settings. For interviews, select the known speaker count for more reliable results. Use **Update speaker labels** to change the count without rerunning Whisper. Check labels before saving voice profiles or exporting. Export before closing the app.

The separate `Transcribe.command` launcher writes plain text beside the audio file.

## Privacy and licensing

Transcription runs locally. Approved voice profiles are stored in the user's Application Support directory. Keep local recordings and exports outside the repository or in the ignored Private directory.

The MIT licence covers this project's code. Third-party components and models retain their own licences. Setup uses [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), [Whisper models](https://huggingface.co/ggerganov/whisper.cpp) and the [whisper.cpp](https://github.com/ggml-org/whisper.cpp) command-line tool.
