# Working with the game binary

```bash
perl pe/harness.pl <exe> info                headers, sections, function count
perl pe/harness.pl <exe> fn    <rva>         which function contains an address
perl pe/harness.pl <exe> near  <rva> [win]   strings around an address -> module
perl pe/harness.pl <exe> str   <regex>       strings matching a pattern
perl pe/harness.pl <exe> xref  <rva|regex>   who references a string
perl pe/harness.pl <exe> calls <rva>         who calls a function
perl pe/harness.pl <exe> cpp                 the engine's source file names
perl pe/harness.pl <exe> rtti  [regex]       classes from RTTI
perl pe/harness.pl <exe> dump  <rva> [n]     hexdump
```

Extracting the script syntax has its own script - see
[Registry tables](#registry-tables-the-syntax-dictionary) below:

```bash
perl pe/dictionary.pl <exe> tables            registries {name -> class} + parameters
perl pe/dictionary.pl <exe> enums             NULL-terminated name tables
perl pe/dictionary.pl <exe> module <file.cpp> strings of every function of a module
perl pe/dictionary.pl <exe> fn <rva> [depth]  strings of a function and its callees
perl pe/dictionary.pl <exe> gen <folder>      writes tables.txt and enums.txt
```

`perl bin/goh pe <command>` and `perl bin/goh dictionary` fill in the exe for you:
`<game>/binaries/x64/call_to_arms.exe`.

---

## Why this works at all

The binary is an unusually friendly target:

| | |
|---|---|
| PDB symbols | none |
| RTTI | ~2900 classes with full namespaces, e.g. `Device::Sound::eManager` |
| `.pdata` | ~85 000 RUNTIME_FUNCTION entries -> **the exact bounds of every function** |
| source names | ~540 `.cpp` file names in assertion messages |
| scripting | LuaBridge + Lua 5.2.3 |
| DRM / anti-cheat | none |

Without symbols you do not know what a function is called - but you know **where it
starts and ends**, because the exception table in `.pdata` lists it. That is enough to
isolate code.

Identifying a module: on assertions the engine reports the source file name. Those names
sit in `.rdata`, and the code reaches them with a RIP-relative `LEA`. Scanning `.text`
for the `48 8D 05` + displacement pattern and matching the target against the strings
gives a map of "this area of code is `eGameEntityPhysics.cpp`".

**Offsets do not carry over between builds.** The game updates every few weeks and
everything moves - the same address in a newer exe lands in a completely different
function. That is why the harness computes the bounds every time instead of keeping
saved addresses.

---

## Example: does a predicate exist

An argument about whether `threating` is a real target-selector predicate or something
made up. The engine parses term names by string and reports `Invalid term name`, so the
table has to be in the binary:

```bash
perl pe/harness.pl $EXE str "out_of_range|time_to_aim"
```

Out came the full list: `unit class threating invisible out_of_range in_ik_range in_range time_to_aim`.
End of discussion.

---

## Example: diagnosing a crash

All that the Windows Event Viewer tells you: exception `0xc0000005`, module
`call_to_arms.exe`, offset `0x72673a`.

```bash
perl pe/harness.pl $EXE fn   0x72673a      # a 180 B function, crash at +0xa
perl pe/harness.pl $EXE dump 0x72673a 16   # mov eax,[rcx+0x1C0]  -> reading a field through NULL
perl pe/harness.pl $EXE near 0x72673a      # neighbourhood: eGameEntityPhysics.cpp
```

Then the question where the null came from. The log had `Entity::Load(): Can't find entity with ID=`:

```bash
perl pe/harness.pl $EXE xref "Can't find entity"
```

One function, in `eEntityTypes.cpp`:

```bash
perl pe/harness.pl $EXE calls <address of that function>    # 116 call sites
```

Almost all of them in the command deserialization block. Conclusion: an incoming
simulation command pointed at an entity that did not exist locally, the resolver
returned null, and the physics code did not check it.

---

## Registry tables: the syntax dictionary

`strblock` finds name tables lying next to each other. It will not find the registries
of actions and terms, because those are not a run of strings - they are an array of
**pairs** in `.data`:

```
{ const char* name, Object* (*factory)() }
```

A name from such a table has **no** reference in the code. `xref cmp_i` returns zero
hits even though `cmp_i` is a real condition term - the code never does a `LEA` on that
string, it reads the pointer from the table. You have to look for a QWORD holding the
string's address in the data sections.

From there the chain is mechanical and leads all the way to parameter names:

```
pair table -> factory -> LEA of the vtable -> RTTI before the vtable -> class name
           -> virtual methods -> strings in them = accepted parameters
```

`pe/dictionary.pl` does exactly that. On the build this was developed against it found
110 registries, 738 names and 76 enum tables, with class names like `Helper::eCmd_spawn`
and `Interaction::eAction_Spawn`. The format of the output is described in
[dictionary.md](dictionary.md).

The dump is raw and **not everything in it is GEM2** - 18 registries are Lua and Xerces.
The class name splits the rest into the engine's three registries (272 names):
`Helper::eTerm_*` are condition terms, the rest of `Helper::*` are trigger actions,
`Interaction::*` are entity-script actions. The rules live in `lib/GOH/Script.pm`.

Building it uncovered two silent bugs in the harness:

- the string scanner had a **4-character minimum**. `tag`, `op`, `no`, `if`, `on` did
  not exist for the harness at all - `fn` on the selector parser did not show the `tag`
  clause. The minimum is 2 now; `GOH_MINSTR=4` brings the old threshold back
- `lea_refs` iterated up to `length-8`, but a `LEA` is 7 bytes - the instruction sitting
  exactly at the end of a function was lost. Small factories end precisely on the `LEA`
  of the vtable, so some classes could not be resolved

Not every registry is a pair table. The predicates of the `advanced` selector mode keep
their name inside a virtual method of the class - for those use
`dictionary.pl module <file.cpp>`, which prints the strings of every function assigned
to the module.

---

## What it cannot do

**It disassembles only partially** - `dis` below covers a subset of instructions, not
all of them. For control-flow analysis at a larger scale you want Ghidra (which needs
Java). There is also [rea](https://github.com/morluto/rea) (MIT), an MCP server that
connects an agent to Ghidra, IDA and Rizin; it needs Node and an installed disassembler.

---

## Three more commands

```bash
perl pe/harness.pl <exe> dis      <rva> [n]   partial disassembler
perl pe/harness.pl <exe> pattern  <hex>       byte search, ?? = any byte
perl pe/harness.pl <exe> strblock <rva>       a contiguous block of strings
```

### `dis`

Decodes the subset of x86-64 that really shows up in prologues and around crashes:
push/pop, mov, lea, arithmetic, test, call, jumps, movzx/movsx, basic SSE. On an unknown
opcode it prints `db XX` and moves one byte on - it never loops, but from that point it
may lose sync.

**It is not a full disassembler.** For control flow at a larger scale set up Ghidra.
This is for a quick "what is at this address" without starting anything.

An address in the middle of an instruction gives nonsense in the first line and
straightens out in the next ones - that is what reading an address from another build
looks like.

### `pattern`

A masked byte search. Key for binary patching: **offsets change with every game
update**, so a patch cannot be pinned to an address. It has to look for a unique byte
pattern and only then know where it is.

```bash
perl pe/harness.pl <exe> pattern "48895c2408 57"     # exact bytes
perl pe/harness.pl <exe> pattern "4889??2408"        # ?? = any byte
```

One hit = the pattern is usable as a patch anchor. Forty = look for a longer one.

### `strblock`

Prints strings lying next to each other, marking bigger gaps. A contiguous block
without gaps is usually a **name table** - which is exactly how the engine keeps its
lists of actions, condition terms and enums.

Example: `strblock` around `eTargetSelectAmmo.cpp` gives the full set of ammo flags at
once - `in_bush`, `enable_for_ai`, `enable_for_user`, `enable_for_human_user`,
`check_grenade`, `ready_for_shot`, `charging`, `ignore`.

The method for finding such tables: `str` the name of the `.cpp` file responsible for a
system, then `strblock` on its address.
