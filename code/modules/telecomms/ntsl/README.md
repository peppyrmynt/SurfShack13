# Nanotrasen Scripting Language

Radio scripting for current Surf Shack 13. The language and callback API follow
[Monkestation's NTSL implementation](https://github.com/Monkestation/Monkestation2.0/tree/master/monkestation/code/modules/NTSL),
with a bounded interpreter and transactional state. The original language was made
by Doohl; Monkestation credits Altoids1, JohnFulpWillard and Gboster-0 for its later
implementation. The Ace integration follows Monkestation's editor design.

## Getting started

Research telecommunications, print a **Telecommunications Traffic Control Console
Board**, and construct the computer. Admin spawn path:
`/obj/machinery/computer/telecomms/traffic`. No station map edits are required.

Use a telecomms-access ID. Select a network and a server within 25 tiles on the
console's level. **Compile and upload**, then **Enable execution**. Successful
compilation resets script state and memory and disables execution until enabled.
Failed compilation preserves the installed script, its state and enabled setting.

The Ace editor includes syntax highlighting, line numbers, indentation, undo and
search. **Ctrl-Shift-B** compiles the current draft directly; **Ctrl-S** keeps the
current draft for this browser session, keyed by round and selected server. The
compile action also saves the draft. Unsaved edits can be lost on closing the
editor or changing servers; use **Save draft** or **Ctrl-S** first.
**Load installed source** discards the draft and reloads the installed program.
The console displays a bounded history of uploads, toggles and memory clears.

## Callback scripts

Top-level code initializes once on compilation. Globals and captured function
variables persist between successful packets. A program declaring the top-level
function `process_signal` uses the callback API:

```c
count = 0;
def process_signal(sig) {
    count += 1;
    sig.content = upper(sig.content) + " (message " + count + ")";
    return sig;
}
```

Return a signal record to relay it. Set `sig.pass = false`, or return `null`, to
block it. A rejected packet is marked handled so a station-bounced radio cannot
send a fallback transmission afterward.

Callbacks process decompressed vocal traffic after the original traffic is logged.
PDA messages are unaffected. A callback runs on a private snapshot of globals,
closures, nested lists and `mem()` storage. Only a successful callback with valid
output commits state and queued output. Errors disable the script, discard the
transaction and leave the original radio transmission unchanged.

Reply to a radio command:

```c
def process_signal(sig) {
    if (lower(sig.content) == "ping") {
        reply = signal("Pong", channels.common, "Telecomms", "Server");
        reply.filters = list(filter_types.loud);
        broadcast(reply);
    }
    return sig;
}
```

## Signal fields and constants

| Field | Meaning |
| --- | --- |
| `sig.content` | Message text |
| `sig.freq` | Frequency; accepts 1459 or 145.9 style |
| `sig.source`, `sig.job` | Displayed name and job; the real speaker is unchanged |
| `sig.pass` | Numeric/boolean flag controlling transmission |
| `sig.filters` | List of approved formatting spans |
| `sig.say`, `sig.ask`, `sig.yell`, `sig.exclaim` | Speech verbs |
| `sig.language` | Read-only incoming language name |
| `sig.sector` | Snapshot of incoming coverage levels; read-only metadata |
| `sig.uuid` | Read-only incoming display identifier |

`channels` contains `common`, `science`, `command`, `medical`, `engineering`,
`security`, `supply`, `service`, `centcom` and `aiprivate`. `filter_types` contains
`robot`, `loud`, `emphasis`, `wacky`, `commanding` and `clown`. Enum properties are
read-only. `languages.common` is the text `"Galactic Common"`.

Source language and actual coverage stay unchanged. Mutating a list obtained from
`sig.sector` changes only script data. This port does not implement Monkestation's
language-changing or coverage-changing APIs, species-specific language constants,
role-specific bans, emag login or job achievements.

## Lists, loops and closures

```c
values = list(1, 2, 3);
settings = list("prefix" = "Station", "values" = values);

def process_signal(sig) {
    for (i = 1; i <= settings["values"].len; i += 1) {
        settings["values"][i] *= 2;
    }
    sig.content = settings["prefix"] + ": " + sig.content;
    return sig;
}
```

Lists support numeric indices starting at 1, string associations, nested lists and
`.len` reads/writes. List methods: `.Add`, `.Copy`, `.Cut`, `.Find`, `.Insert`,
`.Join`, `.Remove`, `.Swap`. Range ends are exclusive; 0 means the end. Numeric
indices and range endpoints must be integers. Associations use text keys of at
most 64 bytes. Cyclic list/record data is rejected.

Functions are first-class values with lexical closures. Conditional and loop
bodies have block scopes; assignments update an existing variable in the enclosing
lexical scope, or create one in the current scope. New `for` initializer variables are
local to that loop. `break`/`continue` cannot cross a function boundary. Returning
from a nested loop returns from the current function.

Syntax: semicolon-terminated statements, brace-delimited bodies, `if`, `elseif`,
`else if`, `else`, `while`, `for`, `break`, `continue`, `def`, `return`, both quote
styles, escaped quotes/backslashes, `\n`, `//` and `/* */` comments. Arithmetic,
comparisons, short-circuit booleans, bitwise operators and compound assignment are
supported. Legacy `^` means exponentiation; backtick means XOR.

## Builtins

| API | Purpose |
| --- | --- |
| `signal(content, freq, source, job, filters)` | Construct a script-owned signal record; arguments are optional |
| `broadcast(record)` | Queue an artificial radio message |
| `remote_signal(freq, code)` | Queue a standard remote-signaler command |
| `mem(key)`, `mem(key, value)` | Read/write persistent data; nested data is copied on write |
| `mem(key, null)`, `clearmem()` | Remove one address or clear memory |
| `vector`, `at`, `copy`, `push_back`, `remove`, `cut`, `swap`, `insert`, `pick` | Legacy list helpers remain available |
| `length`, `find`, `lower`, `upper`, `substr`, `replace`, `repeat`, `reverse`, `proper`, `explode`, `implode` | Text/list helpers |
| `tonum`, `tostring` | Scalar conversion |
| `sqrt`, `abs`, `floor`, `ceil`, `round`, `clamp`, `inrange`, `rand`, `min`, `max`, `sin`, `cos`, `asin`, `acos`, `log`, `prob` | Math; trigonometry uses BYOND degrees |
| `time()`, `timestamp()` | Time-of-day in deciseconds, or `hh:mm:ss` text |

`null`, `true`, `false`, `TRUE`, `FALSE`, `PI`, `E`, legacy `SQURT2`, and the cardinal
directions are predefined. `sleep()` produces an error; global `randseed`, object
reflection and arbitrary game procs are unavailable. Broadcasts and remote signal
commands belong inside callbacks, not top-level initialization.

## Existing scripts

Programs without a top-level `process_signal` declaration retain the original
per-message API, including `$content`, `$freq`, `$source`, `$job`, `$pass`,
`$filters`, `$say`, `$ask`, `$yell`, `$exclaim`, department `$common`-style constants
and `$robot`/`$loud`/`$emphasis`/`$wacky`. Ordinary globals reset for each legacy
execution; `mem()` persists. `$language` is available for inspection only.

```c
$content = upper($content);
```

The old `broadcast(content, freq, source, job, spans, say, ask, yell, exclaim)`
signature and numeric `signal(freq, code)` remain supported. Use `remote_signal`
for new scripts to distinguish commands from the signal-record constructor.

## Resource limits

| Resource | Limit |
| --- | --- |
| Source / tokens | 16,384 bytes / 2,048 tokens |
| Parser, execution and data nesting | 32 |
| Work per execution or state snapshot | 2,000 charged steps, including native text/list work |
| String / list | 4,096 bytes / 64 entries |
| Variables per scope | 128 |
| Tracked allocations per execution/snapshot | 65,536 units |
| Memory addresses | 64; keys up to 64 bytes |
| Compilation | Once per second per server; four globally per second |
| Execution throughput | 20 per second per server; 100 globally |
| Artificial output | Up to two broadcasts and one remote command per two seconds per server; ten outputs globally per second |

Excess incoming traffic passes unchanged. Artificial broadcasts never run scripts
again. Output is sanitized, spans are restricted, frequencies/codes are clamped,
and committed state must fit the next packet's snapshot budget. Source uploads,
toggles, original traffic, errors and remote commands retain administrative logs.
Script state is round-local. Closure/scope cycles are explicitly released when
replacing or discarding state.

## Tests

`/datum/unit_test/ntsl` checks syntax, arithmetic, functions, lists, loops, hostile
input and a deterministic malformed-input corpus. `/datum/unit_test/ntsl_callbacks`
checks persistent closures, nested aliases and rollback. `/datum/unit_test/ntsl_telecomms`
checks the real compiler/server dispatch, modern virtualspeaker fields, approved
spans, failed compilation, memory persistence and rejected-packet fallback flags.

## Security review

The follow-up review corrected an accidental department-to-public-channel retune:
unchanged incoming frequencies now stay exact, and explicit vocal retunes use the
full station band through the host radio sanitizer. Remote controls use the normal
signaller band. Odd-frequency normalization and the host's protected-channel rule
apply to explicit output.

Broadcast content, frequencies, verbs and flat string filters are validated before
committing state. Invalid output disables execution and rolls back memory. Queued
primitive output data is retained independently of the runtime while native radio
delivery yields, and output stops if the originating server is deleted.

Shared compilation/output ceilings prevent adding machines from multiplying those
budgets. Upload source and runtime errors are JSON-escaped in audit messages, and
console history is withheld when the viewer loses telecomms access. Regression
tests cover department routing, invalid-output rollback, multiple-machine budgets
and output lifetime across state replacement.

These checks cover the NTSL port. The accompanying asset-path fixes correct the
base checkout's sound and firedoor filename-case mismatches for Linux builds.
Isolated regression tests do not replace live station gameplay testing.
