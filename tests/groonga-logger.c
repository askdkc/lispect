/* Build once against the pinned public header and load each library in
   its own process. Exercise the real Darwin variadic calling convention. */
#include <groonga/groonga.h>
#include <assert.h>
#include <dlfcn.h>
#include <stdio.h>

static unsigned writes, reopened, closed;
static grn_ctx *context;

static void log_one(grn_ctx *ctx, unsigned flag, const char *timestamp,
                    const char *info, const char *message, void *data) {
  assert(ctx == context && data == &writes && timestamp && *timestamp);
  assert(strstr(info, "|trial") != NULL && flag == GRN_QUERY_LOG_COMMAND);
  char expected[128];
  snprintf(expected, sizeof expected, "%u-東京-49-3.75-51-52-53-54-55", writes);
  assert(!strcmp(expected, message));
  ++writes;
}

static void reopen_log(grn_ctx *ctx, void *data) {
  assert(ctx == context && data == &writes);
  ++reopened;
}

static void close_log(grn_ctx *ctx, void *data) {
  assert(ctx == context && data == &writes);
  ++closed;
}

int main(int argc, char **argv) {
  assert(argc == 2);
  void *lib = dlopen(argv[1], RTLD_LOCAL | RTLD_NOW);
  if (!lib) {
    fprintf(stderr, "%s\n", dlerror());
    return 1;
  }
#define GRN_LINK(name) __typeof__(&grn_##name) name = dlsym(lib, "grn_" #name); assert(name)
  GRN_LINK(init);
  GRN_LINK(fin);
  GRN_LINK(ctx_open);
  GRN_LINK(ctx_close);
  GRN_LINK(query_logger_set);
  GRN_LINK(query_logger_pass);
  GRN_LINK(query_logger_reopen);
  GRN_LINK(query_logger_put);
  assert(init() == GRN_SUCCESS);
  context = ctx_open(0);
  assert(context);
  grn_query_logger logger = {GRN_QUERY_LOG_COMMAND, &writes, log_one, reopen_log, close_log};
  for (int i = 0; i < 2; i++) {
    assert(query_logger_set(context, &logger) == GRN_SUCCESS);
    assert(query_logger_pass(context, GRN_QUERY_LOG_COMMAND));
    assert(!query_logger_pass(context, GRN_QUERY_LOG_CACHE));
    query_logger_reopen(context);
    for (unsigned k = 0; k < 128; k++)
      query_logger_put(context, GRN_QUERY_LOG_COMMAND, "trial", "%u-%s-%lld-%.2f-%d-%d-%d-%d-%d",
                       k + 128*i, "東京", 49LL, 3.75, 51, 52, 53, 54, 55);
    assert(query_logger_set(context, NULL) == GRN_SUCCESS);
    query_logger_put(context, GRN_QUERY_LOG_COMMAND, "idle", "no sink");
  }
  assert(writes == 256 && reopened == 2 && closed == 2);
  assert(ctx_close(context) == GRN_SUCCESS);
  assert(fin() == GRN_SUCCESS);
  puts("256 messages and two reopen/close cycles passed");
}
