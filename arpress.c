/* arpress.c DBFILE PCMFILE TRACKLIST : does a rip match AccurateRip as ANOTHER PRESSING, i.e. at one common shift in samples?
   DBFILE = the disc's dBAR file (an HTTP header in front is skipped). PCMFILE = all audio tracks joined, 16-bit stereo. TRACKLIST = "N SAMPLES V1 V2" per line,
   with the checksums the ripper logged. Those must come out the same here at shift 0, or nothing is said (exit 3).
   Frame-450 checksums give candidate shifts within +/-RANGE; the full v1/v2 checksums decide. Shift -25 = the database's tracks start 25 samples earlier.
   Output: "shift S matched M of T at0 M0", then "track N ok|no CONFIDENCE V1 V2" at that shift. Nothing is ever changed.  cc -O2 -static -o arpress arpress.c */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#define RANGE 5000
#define MAXT 99
static const uint32_t *pcm; static int64_t total; static int nt; static int64_t st[MAXT], len[MAXT];
static uint32_t *ec[MAXT], *e4[MAXT]; static int *cf[MAXT], ne[MAXT];
static uint32_t at(int64_t i){ return i < 0 || i >= total ? 0 : pcm[i]; }
static void crc(int t, int64_t sh, uint32_t *v1, uint32_t *v2){
  uint32_t a = 0, b = 0; int64_t from = t == 0 ? 2940 : 1, to = t == nt - 1 ? len[t] - 2940 : len[t];
  for (int64_t i = from; i <= to; i++){ uint64_t p = (uint64_t)at(st[t] + sh + i - 1) * (uint32_t)i; a += (uint32_t)p; b += (uint32_t)p + (uint32_t)(p >> 32); }
  *v1 = a; *v2 = b; }
static int conf(int t, uint32_t v1, uint32_t v2){ int c = 0; for (int k = 0; k < ne[t]; k++) if (ec[t][k] && (ec[t][k] == v1 || ec[t][k] == v2) && cf[t][k] > c) c = cf[t][k]; return c; }
static uint32_t le(const unsigned char *p){ return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
int main(int c, char **v){
  if (c != 4) { fprintf(stderr, "usage: arpress DBFILE PCMFILE TRACKLIST\n"); return 2; }
  FILE *f = fopen(v[3], "r"); int num[MAXT]; uint32_t w1[MAXT], w2[MAXT]; long long n; if (!f) return 2;
  while (nt < MAXT && fscanf(f, "%d %lld %x %x", &num[nt], &n, &w1[nt], &w2[nt]) == 4) { st[nt] = total; len[nt] = n; total += n; nt++; }
  if (!feof(f) || !nt) { fprintf(stderr, "bad track list\n"); return 2; } fclose(f);
  int fd = open(v[2], O_RDONLY); struct stat s; if (fd < 0 || fstat(fd, &s) || s.st_size != total * 4) { fprintf(stderr, "audio is not as long as the log says\n"); return 3; }
  pcm = mmap(0, s.st_size, PROT_READ, MAP_PRIVATE, fd, 0); if (pcm == MAP_FAILED) return 2;
  static unsigned char d[1 << 20]; if (!(f = fopen(v[1], "rb"))) return 2; size_t z = fread(d, 1, sizeof d - 1, f), p = 0; fclose(f);
  if (!memcmp(d, "HTTP/", 5)) { char *h = strstr((char *)d, "\r\n\r\n"); if (!h || !strstr((char *)d, " 200 ")) { fprintf(stderr, "no database entry\n"); return 4; } p = (unsigned char *)h + 4 - d; }
  if (p >= z) return 4;
  while (p < z) { int k = d[p]; if (k != nt || p + 13 + 9 * (size_t)k > z) { fprintf(stderr, "damaged database entry\n"); return 4; } p += 13;
    for (int t = 0; t < k; t++, p += 9) { int m = ne[t]++; ec[t] = realloc(ec[t], 4 * (m + 1)); e4[t] = realloc(e4[t], 4 * (m + 1)); cf[t] = realloc(cf[t], sizeof(int) * (m + 1)); cf[t][m] = d[p]; ec[t][m] = le(d + p + 1); e4[t][m] = le(d + p + 5); } }
  int m0 = 0; for (int t = 0; t < nt; t++) { uint32_t a, b; crc(t, 0, &a, &b); if (a != w1[t] || b != w2[t]) { fprintf(stderr, "track %d: checksum differs from the log\n", num[t]); return 3; } m0 += conf(t, a, b) > 0; }
  static int cand[2 * RANGE + 1];
  for (int t = 0; t < nt; t++) { if (len[t] < 451 * 588) continue; int64_t b = st[t] + 450 * 588; uint32_t sum = 0, w = 0;
    for (int i = 1; i <= 588; i++) { uint32_t x = at(b - RANGE + i - 1); sum += x; w += x * i; }
    for (int sh = -RANGE; ; sh++) { for (int k = 0; k < ne[t]; k++) if (w && e4[t][k] == w) { cand[sh + RANGE]++; break; } if (sh == RANGE) break;
      uint32_t x = at(b + sh + 588); w = w - sum + 588 * x; sum += x - at(b + sh); } }
  int best = 0, bm = m0;
  for (int k = 0; k <= 2 * RANGE; k++) { int sh = (k + 1) / 2 * (k & 1 ? 1 : -1), m = 0; if (!sh || !cand[sh + RANGE]) continue;      /* nearest shifts first */
    for (int t = 0; t < nt; t++) { uint32_t a, b; crc(t, sh, &a, &b); m += conf(t, a, b) > 0; } if (m > bm) { bm = m; best = sh; } if (bm == nt) break; }
  printf("shift %d matched %d of %d at0 %d\n", best, bm, nt, m0);
  for (int t = 0; t < nt; t++) { uint32_t a, b; crc(t, best, &a, &b); int q = conf(t, a, b); printf("track %d %s %d %08X %08X\n", num[t], q ? "ok" : "no", q, a, b); }
  return 0; }