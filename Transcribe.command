#!/bin/zsh
set -eu
umask 077
export PATH="/opt/homebrew/bin:/usr/bin:/bin"
model="${0:A:h}/.models/ggml-small.bin"
[[ -r "$model" ]] || model="${0:A:h}/Transcribe.app/Contents/Resources/ggml-small.bin"
if (( $# == 0 )); then
  input=$(osascript -e 'POSIX path of (choose file with prompt "Choose an audio file to transcribe locally")') || exit 0
else
  input=${1:a}
fi
tmp=$(mktemp -d)
trap 'rm -f "$tmp/audio.wav" "$tmp/result.txt"; rmdir "$tmp"' EXIT
print -r -- "Transcribing ${input:t} locally…"
ffmpeg -nostdin -loglevel error -i "$input" -vn -ar 16000 -ac 1 -c:a pcm_s16le "$tmp/audio.wav"
whisper-cli -np -m "$model" -l auto -f "$tmp/audio.wav" -otxt -of "$tmp/result"
[[ -s "$tmp/result.txt" ]] || { print "No speech detected."; exit 1; }
out="${input:r}.txt"
i=1
while [[ -e "$out" || -L "$out" ]]; do
  (( ++i ))
  out="${input:r} ($i).txt"
done
setopt noclobber
cat "$tmp/result.txt" > "$out"
print -r -- "Saved $out"
