#include <sherpa-onnx/c-api/c-api.h>
#include <stdio.h>
#include <stdlib.h>
static void extract(FILE *f, const SherpaOnnxWave *w,
                    const SherpaOnnxOfflineSpeakerDiarizationSegment *s, int n,
                    const SherpaOnnxSpeakerEmbeddingExtractorConfig *cfg) {
  const SherpaOnnxSpeakerEmbeddingExtractor *ex =
      SherpaOnnxCreateSpeakerEmbeddingExtractor(cfg);
  if (!ex)
    return;
  int dim = SherpaOnnxSpeakerEmbeddingExtractorDim(ex);
  int previousEnd = 0;
  int *starts = calloc(n, sizeof(int));
  if (!starts)
    return;
  for (int i = 0; i < n; i++) {
    starts[i] = previousEnd;
    if (s[i].end * 16000 > previousEnd)
      previousEnd = (int)(s[i].end * 16000);
  }
  for (int i = 0; i < n; i++) {
    int seen = 0;
    for (int j = 0; j < i; j++)
      if (s[j].speaker == s[i].speaker) {
        seen = 1;
        break;
      }
    if (seen)
      continue;
    const SherpaOnnxOnlineStream *stream =
        SherpaOnnxSpeakerEmbeddingExtractorCreateStream(ex);
    if (!stream)
      continue;
    int used = 0;
    for (int j = i; j < n && used < 320000; j++) {
      if (s[j].speaker != s[i].speaker)
        continue;
      int a = (int)(16000 * s[j].start), b = (int)(16000 * s[j].end);
      if (a < starts[j])
        a = starts[j];
      if (j + 1 < n && b > s[j + 1].start * 16000)
        b = (int)(s[j + 1].start * 16000);
      if (b > w->num_samples)
        b = w->num_samples;
      a += 1600;
      b -= 1600;
      if (b - a < 12800)
        continue;
      if (b - a > 320000 - used)
        b = a + 320000 - used;
      SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, w->samples + a,
                                           b - a);
      used += b - a;
    }
    if (used >= 48000) {
      SherpaOnnxOnlineStreamInputFinished(stream);
      if (SherpaOnnxSpeakerEmbeddingExtractorIsReady(ex, stream)) {
        const float *vec =
            SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(ex, stream);
        if (vec) {
          fprintf(f, "V %d", s[i].speaker);
          for (int k = 0; k < dim; k++)
            fprintf(f, " %.9g", vec[k]);
          fprintf(f, "\n");
          SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(vec);
        }
      }
    }
    SherpaOnnxDestroyOnlineStream(stream);
  }
  free(starts);
  SherpaOnnxDestroySpeakerEmbeddingExtractor(ex);
}

int main(int argc, char **v) {
  if (argc != 6)
    return 1;
  SherpaOnnxOfflineSpeakerDiarizationConfig c = {0};
  c.segmentation.pyannote.model = v[1];
  c.embedding.model = v[2];
  c.segmentation.num_threads = 2;
  c.embedding.num_threads = 2;
  c.clustering.num_clusters = atoi(v[3]);

  c.min_duration_on = 0.2;
  c.min_duration_off = 0.35;
  const SherpaOnnxWave *w = SherpaOnnxReadWave(v[4]);
  if (!w || w->sample_rate != 16000)
    return 2;
  c.clustering.threshold = w->num_samples >= 120 * 16000 ? 0.88 : 0.55;
  const SherpaOnnxOfflineSpeakerDiarization *d =
      SherpaOnnxCreateOfflineSpeakerDiarization(&c);
  if (!d)
    return 3;
  const SherpaOnnxOfflineSpeakerDiarizationResult *r =
      SherpaOnnxOfflineSpeakerDiarizationProcess(d, w->samples, w->num_samples);
  if (!r)
    return 4;
  int n = SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(r);
  const SherpaOnnxOfflineSpeakerDiarizationSegment *s =
      SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(r);
  FILE *f = fopen(v[5], "w");
  if (!f)
    return 5;
  for (int i = 0; i < n; i++)
    fprintf(f, "%.0f %.0f %d\n", s[i].start * 1000, s[i].end * 1000,
            s[i].speaker);
  extract(f, w, s, n, &c.embedding);
  fclose(f);
  SherpaOnnxOfflineSpeakerDiarizationDestroySegment(s);
  SherpaOnnxOfflineSpeakerDiarizationDestroyResult(r);
  SherpaOnnxDestroyOfflineSpeakerDiarization(d);
  SherpaOnnxFreeWave(w);
}
