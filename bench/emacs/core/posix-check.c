/* Check the native Darwin ABI against the installed SDK and loader. */
#include <assert.h>
#include <dlfcn.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

_Static_assert (RTLD_LAZY == 1 && RTLD_GLOBAL == 8, "dlopen flags");
_Static_assert (sizeof (Dl_info) == 32 && offsetof (Dl_info, dli_fname) == 0
                && offsetof (Dl_info, dli_sname) == 16, "Dl_info layout");
extern void *dynlib_open (const char *), *dynlib_open_for_eln (const char *);
extern void *dynlib_sym (void *, const char *);
typedef void (*fn) (void);
extern fn dynlib_func (void *, const char *);
extern void dynlib_addr (fn, const char **, const char **);
extern const char *dynlib_error (void);
extern int dynlib_close (void *);
extern char *tparam (const char *, char *, int, int, int, int, int);
static jmp_buf failed;
void emacs_abort (void) { longjmp (failed, 1); }
char *rt_lp_xstrdup (const char *p) { return strdup (p); }
static char temp[] = "result";
char *tparm (const char *s, ...)
{
  assert (!strcmp (s, "test"));
  va_list ap;
  va_start (ap, s);
  assert (va_arg (ap, int) == -1);
  assert (va_arg (ap, int) == 2);
  assert (va_arg (ap, int) == 3);
  assert (va_arg (ap, int) == -4);
  va_end (ap);
  return temp;
}
int main (void)
{
  assert (!dynlib_open ("/no/such/lispect-library.dylib"));
  assert (dynlib_error ());
  for (int i = 0; i < 2; i++)
    {
      void *h = (i ? dynlib_open_for_eln : dynlib_open) ("/usr/lib/libSystem.B.dylib");
      assert (h);
      fn f = dynlib_func (h, "malloc");
      assert (f && f == (fn) dynlib_sym (h, "malloc"));
      const char *file, *name;
      Dl_info info;
      assert (dladdr ((void *) f, &info));
      dynlib_addr (f, &file, &name);
      assert (file && name && !strcmp (file, info.dli_fname) && !strcmp (name, info.dli_sname));
      dynlib_addr (NULL, &file, &name);
      assert (!file && !name);
      assert (dynlib_close (h) == 1);
    }
  char *s = tparam ("test", NULL, 0, -1, 2, 3, -4);
  assert (s != temp && !strcmp (s, temp));
  free (s);
  if (!setjmp (failed)) { tparam ("", temp, 0, 0, 0, 0, 0); abort (); }
  if (!setjmp (failed)) { tparam ("", NULL, 1, 0, 0, 0, 0); abort (); }
  puts ("Darwin loader, symbol lookup, reverse lookup and tparam passed");
}
