/* A GC callback cannot call into Lisp. Record each unique payload here
   and let Lisp inspect the counts after the collection returns. */
#include <emacs-module.h>
#include <stdlib.h>

int plugin_is_GPL_compatible;
enum { batch = 128 };
static unsigned calls[2 * batch];

static void finalize(void *data) {
  unsigned *counter = data;
  if (!counter || ++*counter != 1) abort();
}

static emacs_value probe(emacs_env *env, ptrdiff_t argc, emacs_value *args,
                         void *data) {
  if (!argc) {
    unsigned count = 0;
    for (unsigned i = 0; i < 2 * batch; ++i) count += calls[i];
    return env->make_integer(env, count);
  }
  if (!env->is_not_nil(env, args[0]))
    return env->make_user_ptr(env, NULL, NULL);
  for (unsigned i = 0; i < batch; ++i) {
    env->make_user_ptr(env, finalize, &calls[i]);
    emacs_value fn = env->make_function(env, 0, 0, probe, NULL, &calls[batch + i]);
    env->set_function_finalizer(env, fn, finalize);
  }
  return env->intern(env, "t");
}

int emacs_module_init(struct emacs_runtime *runtime) {
  emacs_env *env = runtime->get_environment(runtime);
  emacs_value args[] = {env->intern(env, "lp-retire-probe"),
                        env->make_function(env, 0, 1, probe, NULL, NULL)};
  env->funcall(env, env->intern(env, "fset"), 2, args);
  return env->non_local_exit_check(env) != emacs_funcall_exit_return;
}
