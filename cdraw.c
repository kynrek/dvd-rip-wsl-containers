/* cdraw.c DEV FIRST END OUT : one data track of a CD, sectors FIRST..END-1, as raw 2352-byte sectors (sync, header, data, error-correction bytes), for a BIN/CUE copy.
   Build: gcc -O2 -static -o cdraw cdraw.c   (Dockerfile.cyanrip does it)
   Every sector is checked by itself: sync mark, its own address, and the checksum (EDC) that the disc carries. A bad sector is read again up to 20 times.
   Two empty sectors that a burner leaves at the very end of a track can be unreadable (run-out); they are written as zeros and named.
   cdraw toc DEV : one line "TRACK FIRST END" per data track. END: the next track or the lead-out, less the 150-sector pause before a song, or the 11400-sector gap before the last session.
   Last line on stdout: "cdraw mode M sectors N checked C nocheck U bad B runout R"   exit 0 only when bad = 0 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <scsi/sg.h>
#include <linux/cdrom.h>
#define S 2352
static uint32_t T[256];
static uint32_t edc(const uint8_t *p, int n) { uint32_t c = 0; while (n--) c = c >> 8 ^ T[(c ^ *p++) & 255]; return c; }
static uint32_t le(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static int bcd(int v) { return v / 10 << 4 | v % 10; }
static int rd(int fd, int lba, int n, uint8_t *b) {
  uint8_t c[12] = {0xBE, 0, lba >> 24, lba >> 16, lba >> 8, lba, 0, 0, n, 0xF8, 0, 0}, s[32] = {0}; sg_io_hdr_t h = {0};
  h.interface_id = 'S'; h.cmd_len = 12; h.cmdp = c; h.dxfer_direction = SG_DXFER_FROM_DEV; h.dxfer_len = n * S; h.dxferp = b; h.sbp = s; h.mx_sb_len = 32; h.timeout = 60000;
  return ioctl(fd, SG_IO, &h) || h.status || h.host_status || h.driver_status || h.resid; }
/* 1 = checksum right, 2 = no checksum on this kind of sector, 0 = wrong */
static int ok(const uint8_t *b, int lba, int *mode) {
  static const uint8_t y[12] = {0, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 0}; int a = lba + 150;
  if (memcmp(b, y, 12) || b[12] != bcd(a / 4500) || b[13] != bcd(a / 75 % 60) || b[14] != bcd(a % 75)) return 0;
  int m = b[15] & 3; if (m) *mode = m;
  if (m == 1) return edc(b, 2064) == le(b + 2064);
  if (m == 2) { if (memcmp(b + 16, b + 20, 4)) return 0;
    if (b[18] & 0x20) return le(b + 2348) == 0 ? 2 : edc(b + 16, 2332) == le(b + 2348);
    return edc(b + 16, 2056) == le(b + 2072); }
  return 2; }
static int toc(const char *dev) {
  int fd = open(dev, O_RDONLY | O_NONBLOCK); struct cdrom_tochdr h; if (fd < 0 || ioctl(fd, CDROMREADTOCHDR, &h)) return 2;
  struct cdrom_multisession m = {0}; m.addr_format = CDROM_LBA; int last = ioctl(fd, CDROMMULTISESSION, &m) || !m.xa_flag ? -1 : m.addr.lba;
  for (int t = h.cdth_trk0; t <= h.cdth_trk1; t++) { struct cdrom_tocentry a = {0}, b = {0}; a.cdte_format = b.cdte_format = CDROM_LBA; a.cdte_track = t; b.cdte_track = t < h.cdth_trk1 ? t + 1 : CDROM_LEADOUT;
    if (ioctl(fd, CDROMREADTOCENTRY, &a) || ioctl(fd, CDROMREADTOCENTRY, &b)) return 2;
    if (!(a.cdte_ctrl & CDROM_DATA_TRACK)) continue;
    int e = b.cdte_addr.lba; if (t < h.cdth_trk1) e -= e == last ? 11400 : (b.cdte_ctrl & CDROM_DATA_TRACK) ? 0 : 150;
    printf("%d %d %d\n", t, a.cdte_addr.lba, e); }
  return 0; }
int main(int c, char **v) {
  if (c == 3 && !strcmp(v[1], "toc")) return toc(v[2]);
  if (c != 5) return 2;
  int from = atoi(v[2]), end = atoi(v[3]), fd = open(v[1], O_RDONLY | O_NONBLOCK); FILE *o = fopen(v[4], "wb"); 
  if (fd < 0 || !o || end <= from) { perror("cdraw"); return 2; }
  for (int i = 0; i < 256; i++) { uint32_t e = i; for (int k = 0; k < 8; k++) e = e >> 1 ^ (e & 1 ? 0xD8018001u : 0); T[i] = e; }
  static uint8_t b[26 * S]; long good = 0, un = 0, bad = 0, run = 0; int mode = 0;
  for (int l = from; l < end;) { int n = end - l < 26 ? end - l : 26, all = !rd(fd, l, n, b);
    for (int i = 0; i < n; i++) { uint8_t *p = b + i * S; int r = all ? ok(p, l + i, &mode) : 0, got = all;
      for (int t = 0; !r && t < (l + i >= end - 2 ? 4 : 20); t++) { got = !rd(fd, l + i, 1, p); r = got ? ok(p, l + i, &mode) : 0; }
      if (r == 1) good++; else if (r == 2) un++; else if (!got && l + i >= end - 2) { run++; memset(p, 0, S); printf("sector %d: run-out at the end of the track, not readable, zeros\n", l + i); }
      else { bad++; if (!got) memset(p, 0, S); printf("sector %d: %s\n", l + i, got ? "checksum wrong" : "not readable, zeros"); } }
    if (fwrite(b, S, n, o) != (size_t)n) { perror("write"); return 2; }
    if ((l - from) / 5000 != (l + n - from) / 5000) { fprintf(stderr, "data track %d%%\n", (int)(100L * (l + n - from) / (end - from))); }
    l += n; }
  if (fclose(o)) { perror("write"); return 2; }
  printf("cdraw mode %d sectors %d checked %ld nocheck %ld bad %ld runout %ld\n", mode, end - from, good, un, bad, run); return bad ? 1 : 0; }
