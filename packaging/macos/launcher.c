// The program that macOS starts. It runs the same launcher as Linux, which is in the Resources folder.
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  char path[PATH_MAX], real[PATH_MAX], script[PATH_MAX];
  uint32_t size = sizeof path;
  if (_NSGetExecutablePath(path, &size) != 0 || !realpath(path, real)) return 1;
  if (snprintf(script, sizeof script, "%s/../Resources/neovim-ide", dirname(real)) >= (int)sizeof script) return 1;
  char **arguments = calloc((size_t)argc + 2, sizeof *arguments);
  if (!arguments) return 1;
  int count = 0;
  arguments[count++] = "/bin/bash";
  arguments[count++] = script;
  // Older versions of macOS add the number of the process.
  for (int i = 1; i < argc; i++)
    if (strncmp(argv[i], "-psn_", 5) != 0) arguments[count++] = argv[i];
  execv(arguments[0], arguments);
  perror("Neovim IDE");
  return 1;
}
