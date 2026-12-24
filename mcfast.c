/* mcfast.c: LD_PRELOAD for cyanrip. cyanrip calls cdio_get_media_changed() once per sector; each call costs two SCSI commands (GET EVENT STATUS, TEST UNIT READY),
   about 3 ms over USB/IP, which holds every drive at 4-5x. Here the drive is really asked at most 4 times a second. The kernel remembers a change until it is asked,
   so a swapped disc is still seen. Nothing else is touched.
   Build: gcc -O2 -shared -fPIC -o mcfast.so mcfast.c -ldl   (Dockerfile.cyanrip does it) */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <time.h>
typedef struct _CdIo CdIo_t;
int cdio_get_media_changed(CdIo_t *p) {
  static int (*real)(CdIo_t *); static double last; static CdIo_t *lp;
  struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); double n = t.tv_sec + t.tv_nsec / 1e9;
  if (!real) real = (int (*)(CdIo_t *))dlsym(RTLD_NEXT, "cdio_get_media_changed");
  if (!real) return -1;
  if (p == lp && n - last < 0.25) return 0;
  int r = real(p); lp = p; clock_gettime(CLOCK_MONOTONIC, &t); last = t.tv_sec + t.tv_nsec / 1e9; return r;
}

/* CDs with a data track after the songs (enhanced CD, CD-Extra): with a positive read offset cyanrip asks for one or two sectors past the last song. Those lie in the
   gap before the data session, no drive can read them, and libcdio-paranoia then loops for ever at 99.9% of the last song. At the end of a normal disc cyanrip fills in
   silence itself; here the same is done for this gap, and only there: real sectors are never replaced. The number of silent sectors is written to the output. Needs CDDEV=/dev/srN. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <linux/cdrom.h>
static long gap_from = -1, gap_to = -1, cur = -1, silent;
static int16_t zero[CD_FRAMESIZE_RAW / 2];
__attribute__((constructor)) static void toc(void) {
  const char *d = getenv("CDDEV"); int fd = d ? open(d, O_RDONLY | O_NONBLOCK) : -1; if (fd < 0) return;
  struct cdrom_tochdr h; struct cdrom_tocentry a = {0}, b = {0}; struct cdrom_multisession m = {0}; m.addr_format = CDROM_LBA;
  if (!ioctl(fd, CDROMREADTOCHDR, &h) && h.cdth_trk1 > h.cdth_trk0) {
    b.cdte_track = h.cdth_trk1; a.cdte_track = h.cdth_trk1 - 1; a.cdte_format = b.cdte_format = CDROM_LBA;
    if (!ioctl(fd, CDROMREADTOCENTRY, &a) && !ioctl(fd, CDROMREADTOCENTRY, &b) && (b.cdte_ctrl & CDROM_DATA_TRACK) && !(a.cdte_ctrl & CDROM_DATA_TRACK)
        && !ioctl(fd, CDROMMULTISESSION, &m) && m.xa_flag && m.addr.lba == b.cdte_addr.lba && b.cdte_addr.lba - 11400 > a.cdte_addr.lba) {
      gap_to = b.cdte_addr.lba; gap_from = gap_to - 11400; } }
  close(fd);
}
int32_t cdio_paranoia_seek(void *p, int32_t off, int how) {
  static int32_t (*real)(void *, int32_t, int); if (!real) real = (int32_t (*)(void *, int32_t, int))dlsym(RTLD_NEXT, "cdio_paranoia_seek");
  cur = how == SEEK_SET ? off : -1;
  if (gap_from >= 0 && cur >= gap_from && cur < gap_to) return 0;      /* the next read comes from below, not from the drive */
  return real(p, off, how);
}
int16_t *cdio_paranoia_read_limited(void *p, void (*cb)(long, int), int tries) {
  static int16_t *(*real)(void *, void (*)(long, int), int); if (!real) real = (int16_t *(*)(void *, void (*)(long, int), int))dlsym(RTLD_NEXT, "cdio_paranoia_read_limited");
  long c = cur; if (cur >= 0) cur++;
  if (gap_from >= 0 && c >= gap_from && c < gap_to) { silent++; fprintf(stderr, "\nsector %ld is past the last song (gap before the data track): silence, %ld so far\n", c, silent); return zero; }
  return real(p, cb, tries);
}
