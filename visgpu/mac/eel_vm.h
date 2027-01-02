#ifndef MACAMP_EEL_VM_H
#define MACAMP_EEL_VM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EelVM EelVM;
typedef struct EelProgram EelProgram;

EelVM* eel_vm_create(void);
void eel_vm_destroy(EelVM* vm);

void eel_vm_set_var(EelVM* vm, const char* name, double val);
double eel_vm_get_var(EelVM* vm, const char* name);

/* Shared global megabuf persists across VMs like NSEEL global RAM (gmegabuf). */
double eel_global_mem_read(uint64_t idx);
void eel_global_mem_write(uint64_t idx, double val);

/* Compiles EEL source to stack bytecode once. Returns NULL on syntax error (message in errbuf). */
EelProgram* eel_program_compile(const char* code, char* errbuf, int errcap);
void eel_program_free(EelProgram* p);

/* Executes compiled program. Returns top-of-stack result (0 if empty program). */
double eel_program_run(EelVM* vm, const EelProgram* prog);

/* Built-in scalar math helpers shared with tests. */
double eel_pow(double a, double b);

#ifdef __cplusplus
}
#endif

#endif
