# Output Modes

Two **Output Modes** are supported: `:json` and `:hash`. Each produces a different
**Generated Class** with different internal structure, selected at **Compile** time.

## `:json`: String via Oj::StringWriter

### Shape

```ruby
class PostSerializer_JSON < ParentClass
  FIELD_INDEX = {id: 0, title: 1}.freeze
  POOL = Panko::CodeGen::WritersPool::IsolatedExecutionState.new

  # Public
  def serialize_one(record, context: nil, scope: nil, filters: nil)
    filters = Panko::CodeGen::Filter.wrap(filters, FIELD_INDEX)
    writer = POOL.checkout
    result = nil
    begin
      _write_one(record, writer, context, scope, filters)
      result = writer.to_s
      result.chomp!
      result
    ensure
      POOL.checkin(writer, result)
    end
  end

  def serialize_many(records, context: nil, scope: nil, filters: nil)
    filters = Panko::CodeGen::Filter.wrap(filters, FIELD_INDEX)
    writer = POOL.checkout
    result = nil
    begin
      writer.push_array
      records.each { |r| _write_one(r, writer, context, scope, filters) }
      writer.pop
      result = writer.to_s
      result.chomp!
      result
    ensure
      POOL.checkin(writer, result)
    end
  end

  # Internal: invoked by this class and by parent Generated Classes (Composition)
  def _write_one(record, writer, context, scope, filters)
    writer.push_object
    # ... emitted attribute / method_attribute / association writes ...
    writer.pop
  end
end
```

### Writer lifecycle

- Each **Generated Class** holds a class-level `POOL` constant pointing at a
  `WritersPool` instance ([`lib/panko/code_gen/writers_pool.rb`](../../lib/panko/code_gen/writers_pool.rb)).
  Every pool reads the same storage key (`WritersPool::STORAGE_KEY`), so all **Generated
  Classes** share one stack per fiber. A **Writer** is only checked out for the length of a
  call, so sharing it across classes is safe.
- `serialize_one` / `serialize_many` call `POOL.checkout` at the top, thread the
  **Writer** through `_write_one` (and through **Composition** as an explicit positional
  argument), call `writer.to_s`, then call `POOL.checkin(writer, result)` from an `ensure`
  block. `result` starts as `nil`, so a body that raises drops the **Writer**.
- `checkin` drops the **Writer** when `result` is larger than
  `Panko::Config.writer_pool_max_bytes` (default 1 MB). `Oj::StringWriter#reset` rewinds the
  cursor but keeps the grown buffer, so without this limit each fiber would hold its
  largest output for as long as it lives.
- The pool's storage is **fiber-local**. The `WritersPool::ThreadLocal` backend uses
  `Thread.current[]`, which is fiber-local per MRI (`Thread#[]` is fiber-local, not thread-local). When
  `ActiveSupport::IsolatedExecutionState` is loaded (Rails 7.0+), the
  `WritersPool::IsolatedExecutionState` backend is selected instead, aligning the pool's
  locality with AR ConnectionPool's locality (per-thread under Puma, per-fiber under
  Falcon). Backend selection happens once at **Compile** via
  `defined?(ActiveSupport::IsolatedExecutionState)` and is baked into the emitted source
  as a literal class name: no per-call branching.
- The **Writer** is reset (via `Oj::StringWriter#reset`) on `checkin`, not on `checkout`.
  This means the pool's slot holds a clean, empty-buffered **Writer** between calls; the
  high-water mark of one call's buffer doesn't leak into an unrelated call's `to_s` if
  the latter happens to fault before writing.
- Reentrancy is handled by the LIFO stack itself, with no depth counter or in-use flag. A
  **Method Attribute** body that re-enters `serialize_one` (either on the same
  **Generated Class** in a recursive shape or on a different one) finds
  the stack empty at depth 2 and allocates a fresh **Writer**; the matching
  `checkin` returns it; subsequent calls at the same depth reuse without further
  allocation. Steady-state stack size equals the peak observed reentrancy depth on that
  fiber.

### Output shape

- `serialize_one` → a JSON object: `{"id":1,"title":"..."}`.
- `serialize_many` → a JSON array: `[{...}, {...}]`.
- When `Config#supports_root_key: true` and `root_key:` is passed, the output is wrapped:
  `{"post":{...}}` / `{"posts":[...]}`.

### Null **Association** handling

When a `has_one` **Association**'s **Source** returns `nil`, **Generated Class** writes
`"key":null` by default (configurable via `Config#null_for_missing_has_one: false` to omit).

`has_many` **Associations** whose **Source** returns an empty collection emit `"key":[]`, and
`"key":null` when it returns `nil`. No config knob for either.

## `:hash`: Ruby Hash with string keys

### Shape

```ruby
def serialize_one(record, context: nil, scope: nil, filters: nil)
  if filters.nil? || filters.empty?
    _to_hash_unfiltered(record, context, scope)
  else
    filters = Panko::CodeGen::Filter.wrap(filters, FIELD_INDEX)
    _to_hash(record, context, scope, filters)
  end
end

def serialize_many(records, context: nil, scope: nil, filters: nil)
  if filters.nil? || filters.empty?
    records.map { |r| _to_hash_unfiltered(r, context, scope) }
  else
    filters = Panko::CodeGen::Filter.wrap(filters, FIELD_INDEX)
    records.map { |r| _to_hash(r, context, scope, filters) }
  end
end

def _to_hash(record, context, scope, filters)
  result = {}
  # ... emitted attribute / method_attribute / association writes into result ...
  result
end

def _to_hash_unfiltered(record, context, scope)
  # When all fields are unconditional (attributes + leading unconditional associations),
  # emits a direct Hash literal:
  {
    "id" => Panko::CodeGen.cast_datetime(record.id),
    "title" => Panko::CodeGen.cast_datetime(record.title)
  }
end
```

### Unfiltered Hash literal fast path

- When `filters` is `nil` or empty, `serialize_one` / `serialize_many` dispatch to
  `_to_hash_unfiltered(record, context, scope)`, bypassing `Filter.wrap` and every
  per-field `(m0 & bit) == 0` mask check. Under `guarded_model: true`, a record whose class does not
  match the model falls back to `_generic_to_hash(..., Filter::None)`, which still runs
  those checks (`Filter::None.drops_mask` is 0, so none drops).
- Fields are partitioned in `FieldWalk` order (`attributes` → `associations` →
  `method_attributes`) to preserve exact Ruby Hash key insertion order:
  - The **literal prefix** holds all `attributes` plus contiguous leading `associations`
    that always write their key (`if:` is nil, `variants` is empty, and either
    `kind == :has_many` or `Config#null_for_missing_has_one: true`).
  - `method_attributes` are in the literal too when every association is. One that returns
    `SKIP` gets a placeholder `nil`, and `result.delete(k)` removes its key after the literal.
    On Ruby 4.1 adding a key to a built Hash costs much more than on 4.0, so the common
    no-`SKIP` record pays only an identity check. A method attribute that skips on most
    records is slower this way.
  - Otherwise the associations from the first conditional/variant/omittable-nil one onwards,
    and then all `method_attributes`, are emitted as imperative `result[k] = ...` writes
    after `result = { ... }` (or `result = {}` if the literal prefix is empty).
  - An all-unconditional descriptor emits a single `{ ... }` expression (or `{}` when
    empty), letting Ruby size the Hash once at allocation without incremental table
    growth or `result[k] = ...` writes.
- The filtered `_to_hash` path adds keys one by one, except in a serializer with 4 to 8
  `attributes` (`HashSink::FILTERED_LITERAL_ATTRIBUTES`) and no `omit_nil_attributes`. There a
  `case` on the drops mask picks a ready literal: one with every attribute, and one per attribute
  without its key. A dropped attribute is never read. A filter that drops two or more attributes
  adds keys one by one, because a literal for every combination would be too much code.
- In the filtered `_to_hash` path, associations check whether `child_filter.equal?(Panko::CodeGen::Filter::None)`
  and dispatch unfiltered child subtrees directly to `_to_hash_unfiltered`.
- On **Generic** descriptors above `FUSED_DISPATCH_MAX_FIELDS`, `_to_hash_unfiltered`
  splits into `_to_hash_unfiltered_hash` and `_to_hash_unfiltered_object`, matching `_to_hash`.
- On **Specialized** descriptors with `Config#guarded_model: true`, a non-matching
  record falls back to `_generic_to_hash(record, context, scope, Panko::CodeGen::Filter::None)`.

### Key format

- Default: **string keys** (`{"id" => 1, "title" => "..."}`). Matches JSON round-trip
  semantics, matches Panko's current Hash-mode convention, matches `as_json`.
- Controlled by `Config#hash_output_key_type`: `:string` (default) or `:symbol`. See
  [config.md](config.md). Applies uniformly to every **Field** (**Attributes**, **Method
  Attributes**, and **Associations**) at every nesting depth.
- String keys are frozen literals under the `frozen_string_literal: true` pragma, no
  per-call allocation. Symbol keys are always interned.

### Output shape

- `serialize_one` → one Hash.
- `serialize_many` → `Array<Hash>`.
- When `Config#supports_root_key: true` and `root_key:` is passed, wrapped:
  `{"post" => {...}}` / `{"posts" => [...]}`.

### Null **Association** handling

- `has_one` returning `nil`: writes `"key" => nil` by default (configurable).
- `has_many` returning empty: writes `"key" => []`; returning `nil`: writes `"key" => nil`.

## Composition across modes

A **Generated Class** in `:json` mode holds nested **Generated Class** instances that are
also in `:json` mode. Same for `:hash`. There is no cross-mode composition. If a consumer
wants both modes, they **Compile** both and hold them independently.

## Why two Generated Classes per Descriptor, not two methods on one class

- Every call site in `PostSerializer_JSON` dispatches to `CommentSerializer_JSON#_write_one`:
  a single receiver class and method, so monomorphic. YJIT/ZJIT specialize hard.
- Each class carries only the code actually used: no dead method bodies.
- **Dump** output is focused: one file shows only the mode you care about.
- Lazy: a consumer that only serves JSON never **Compile**s the Hash variant.
