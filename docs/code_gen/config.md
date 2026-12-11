# Config

The **Config** is a compile-time settings struct passed to **Compile**. Its values are
baked into the emitted code: no runtime branching for configured behaviors.

## Shape

```ruby
module Panko::CodeGen
  Config = Data.define(
    :null_for_missing_has_one,   # Boolean; default: true
    :supports_root_key,          # Boolean; default: false
    :hash_record_key_type,       # :string | :symbol; default: :string, generic path only
    :hash_output_key_type,       # :string | :symbol; default: :string, Hash mode output
    :json_column_emit,           # :wire_format | :html_safe; default: :wire_format, JSON-column emit shape
    :guarded_model,              # Boolean; default: false; per-record Model guard on the Specialized path
    :omit_nil_attributes         # Boolean; default: false; a nil Attribute writes no key
  )
end
```

All fields default to sensible values so most callers can omit the config entirely
(`Panko::CodeGen.compile(descriptor, output: :json)`).

## Fields

### `null_for_missing_has_one` (default: `true`)

When a `has_one` **Association**'s **Source** method returns `nil`:

- `true` (default): write the key with `null` / `nil` value in the output.
- `false`: omit the key entirely.

No runtime cost: the emitted code branch is chosen at **Compile** time.

### `supports_root_key` (default: `false`)

Controls whether the **Generated Class** supports per-call **Root Key** wrapping.

- `false`: the `serialize_one` / `serialize_many` methods have no `root_key:` kwarg. Passing
  one raises `ArgumentError`. Zero runtime overhead.
- `true`: the methods gain a `root_key:` kwarg defaulting to `nil`. When truthy, the output
  is wrapped with that string key. One branch per call.

The caller supplies the wrapping key at call time, not at **Compile** time, so one
**Generated Class** can serve multiple endpoints with different wrappers (e.g., `"post"` vs
`"latest_post"`). The key must be a non-empty String or `nil`; empty String, Symbol, or
any other value raises `ArgumentError` at call time. See
[generated-class.md](generated-class.md) for the full kwarg contract.

### `hash_record_key_type` (default: `:string`)

Controls the lookup form emitted for Hash **Records**: the `record.is_a?(Hash)` arm of
`_write_one` / `_to_hash`, or the per-shape Hash helper above the fused-dispatch
threshold (generic path only: the specialized path contractually assumes instances of
the declared **Models**, not Hashes).

- `:string`: emits `record["id"]`. Matches `JSON.parse` output and Panko's current convention.
- `:symbol`: emits `record[:id]`. Matches Ruby literal hashes and ActionController params.

The choice is baked in at **Compile** time: one monomorphic lookup form per class. Mixed-key Hashes (both `"id"` and `:id`) are not supported; callers normalize upstream
if needed.

### `hash_output_key_type` (default: `:string`)

Controls the key type emitted in the **Hash Output Mode** output. Applies uniformly to
every **Field** (**Attributes**, **Method Attributes**, and **Associations**) at every
nesting depth.

- `:string`: emits `result["id"] = ...`. Matches Panko, JSON round-tripping, and
  `as_json`. Keys are frozen string literals under `frozen_string_literal: true`.
- `:symbol`: emits `result[:id] = ...`. Symbols in Ruby are always interned; symbol
  literals from emitted source are always frozen.

Uniformity across the tree is a consequence of **Compile** propagating the same **Config**
to every nested **Descriptor** it compiles. Do not mix `hash_output_key_type` values across
a parent and its nested **Generated Classes** by manually re-compiling with a different
**Config**: the output will have inconsistent key types and round-trip behavior will
break. (The library does not enforce this at runtime; it's a caller contract.)

No effect on **JSON Output Mode**: JSON keys are always strings per the spec.

### `json_column_emit` (default: `:wire_format`)

Controls how AR `:json`- and `:jsonb`-column **Attributes** emit on the **Specialized
path** in **JSON Output Mode**. Read at **Compile** time; each **Generated Class** embeds
exactly one shape.

- `:wire_format` (default): reads the raw stored bytes via
  `read_attribute_before_type_cast`, validates well-formedness via
  `Panko::CodeGen.valid_json?` (`Oj::Parser.new(:validate)` with `just_one = true` on
  Oj >= 3.17.8; on older Oj, falls back to `Oj.sc_parse(mode: :strict)`, which rejects
  empty/whitespace-only/leading-whitespace strings but accepts `NaN`/`Infinity`,
  back-to-back documents, and invalid UTF-8 inside strings), and
  pushes them verbatim through `Oj::StringWriter#push_json`. Matches Panko 0.8.5
  byte-for-byte. Does **not** HTML-escape `<` / `>` / `&` or U+2028 / U+2029, deferring
  HTML safety to the consumer's HTML layer. `Oj::Parser#parse` freezes the String it is
  given: raw bytes read from the database are frozen in place, while a String the caller
  assigned to the attribute is validated through a copy and stays mutable.
  `Oj::Parser`'s nesting stack holds 1024 levels, so a document nested deeper is checked
  with `Oj.sc_parse` instead.
- `:html_safe`: routes through `Hash#as_json` and Oj `:rails` mode. HTML-escapes `<` /
  `>` / `&` and U+2028 / U+2029 the way `ActiveSupport::JSON.encode` does. Slower than
  `:wire_format` and allocates more, because the column is parsed and re-encoded.

`:html_safe` exists for the case where the output is embedded directly in HTML script tags
without a sanitizer at the HTML layer (uncommon).

Detection of JSON-typed columns uses `is_a?(::ActiveRecord::Type::Json)`. It is
adapter-agnostic; matches `t.json` and `t.jsonb` on every supported backend; correctly
rejects `encrypts :metadata` (sibling type, not a subclass) and `serialize :m, coder:`
(also a sibling). Generic-path **Descriptors** (`model: nil`) are unaffected, the knob
applies only to the **Specialized path**.

### `guarded_model` (default: `false`)

Controls whether a **Specialized path** **Generated Class** trusts the caller's **Model**
contract or verifies it per record.

- `false` (default): the Specialized bodies assume every **Record** is an instance of the
  **Descriptor**'s **Model**: the original contract, appropriate when the caller controls
  what it serializes.
- `true` (the auto-specialization shape): `_write_one` / `_to_hash` open with a
  `record.instance_of?(<Model>)` guard; a mismatched **Record** delegates to an inline
  generic twin body (`_generic_write_one` / `_generic_to_hash`: same **Fields**, duck
  dispatch, Hash branch), so a class compiled for one record class can never emit wrong
  output for another. Requires `descriptor.model` to be a *named* class, the guard
  references it by constant path.

No effect on the generic path (`model: nil`): there is nothing to guard.
See [auto-specialization.md](auto-specialization.md) for who sets this and why.

### `omit_nil_attributes` (default: `false`)

Controls what an **Attribute** whose value is `nil` writes.

- `false` (default): the key with `null` / `nil`, as before.
- `true`: each **Attribute** read is held in `value` and written only `unless value.nil?`,
  on the generic and Specialized paths, in both **Output Modes**. On the Specialized
  path a `json` / `jsonb` column whose stored text is the JSON `null` literal is
  skipped too, so both paths agree with the typed read.

**Method Attributes** and **Associations** are not affected: a **Method Attribute**
already omits its key by returning **SKIP**, and `has_one` has
`null_for_missing_has_one`. With `false` the emitted code is unchanged.

Panko fills it from `Panko::Config.omit_nil_attributes` when it compiles a serializer.

## What belongs in Config vs elsewhere

- **Compile-time toggles that change emitted code** → Config.
- **Values supplied per call** → method kwargs on the **Generated Class**.
- **Descriptor-level facts** (e.g., **Models**) → the **Descriptor** itself.

## Immutability

Config is a frozen `Data` value. No library-wide mutable singleton. No `Panko::CodeGen.configure { ... }`
block. If a caller wants a shared default **Config**, they keep their own constant.

This avoids the class of bug where a global mutable config change invalidates cached
**Generated Classes** held elsewhere.

(`Panko.configure` / `Panko::Config` is a different layer: Panko's *runtime* settings for
the auto-specialization cache, not the engine's compile-time Config. See
[docs/configuration.md](../configuration.md).)

## Future fields

No additional fields are currently planned. In particular, filter-related toggles
are explicitly **not** planned: filters are a default feature, unconditional.
See [filters.md](filters.md).
