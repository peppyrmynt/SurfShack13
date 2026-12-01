/// All limits apply to untrusted player input, including compilation.
#define NTSL_MAX_SOURCE 16384
#define NTSL_MAX_TOKENS 2048
#define NTSL_MAX_DEPTH 32
#define NTSL_MAX_STEPS 2000
#define NTSL_MAX_STRING 4096
#define NTSL_MAX_VECTOR 64
#define NTSL_MAX_VARIABLES 128
#define NTSL_MAX_MEMORY 64
#define NTSL_MAX_ALLOCATIONS 65536
#define NTSL_RETURN 1
#define NTSL_BREAK 2
#define NTSL_CONTINUE 3

/// Shared ceilings prevent building more servers from multiplying expensive work.
#define NTSL_MAX_COMPILATIONS_PER_SECOND 4
#define NTSL_MAX_OUTPUTS_PER_SECOND 10
