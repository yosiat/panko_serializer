# Compilation

**Compile** is the library's single primary entry point. It turns a **Descriptor** into a
**Generated Class**.

## Signature

```ruby
Panko::CodeGen.compile(
  descriptor,              # Descriptor
  output:,                 # :json or :hash
  config: Config.new(...)  # optional; defaults to library-default values
) # => Generated Class
```

**Compile** is a **pure function** of its inputs. Calling it twice with the same inputs
produces two independent, functionally-identical **Generated Classes**. No memoization is
done inside the library. Callers (Panko) cache at their discretion.

The module-level method is a thin facade around the **Compiler** class:

```ruby
def self.compile(descriptor, output:, config: Config.new)
  Compiler.new(descriptor, output:, config:).compile
end
```

**Compiler** drives the **Generator** (which uses the **Code Builder**) to produce source,
then materializes the source into a class via `module_eval`. See
[structure.md](structure.md) for the layered architecture and the same pattern for **Dump**.

## Output per call

One **Generated Class** is returned. A consumer that wants both JSON and Hash output for the
same **Descriptor** must call **Compile** twice: once per **Output Mode**.

```ruby
post_json = Panko::CodeGen.compile(post_descriptor, output: :json)
post_hash = Panko::CodeGen.compile(post_descriptor, output: :hash)
```

The two classes have identical public method names (`serialize_one`, `serialize_many`) but
different implementations specialized for their **Output Mode**. See [output-modes.md](output-modes.md).

## Composition of nested Associations

**Composition** is the architectural choice for handling **Associations**: each inner
**Descriptor** **Compile**s to its own **Generated Class**, and the parent's **Generated Class**
holds nested instances as ivars populated by its constructor.

```ruby
class PostSerializer_JSON
  def initialize(descriptor:)
    @comments_serializer = CommentSerializer_JSON.new(descriptor: descriptor.associations[0].descriptor)
    @author_serializer   = AuthorSerializer_JSON.new(descriptor: descriptor.associations[1].descriptor)
    # ... Callables hoisted to ivars
  end
end
```

Rationale:

1. Each method body stays small → YJIT/ZJIT compilation heuristics trigger reliably.
2. Every call site is monomorphic (`@comments_serializer._write_one(...)` always sees
   `CommentSerializer_JSON`).
3. Changing a nested **Descriptor** does not require regenerating every parent.
4. Dump output is human-readable: one file per **Descriptor** × **Output Mode**.

Inlining is explicitly rejected for v1. Opt-in inlining as a micro-optimization may revisit
in a future version once benchmarks identify dispatch as a real cost.

## Recursive Descriptors

Self-recursion (`Comment has_many :replies` → `Comment`) and mutual recursion
(A → B → A) are both supported. See "Recursive Descriptors" in [descriptor.md](descriptor.md)
for the data-shape contract.

**Compile**-time handling:

- **Compile** maintains an identity-keyed cache during recursive descent:
  `{descriptor.__id__ => generated_class}`. When the **Generator** walks an **Association**
  whose `descriptor` is already in the cache (including the currently-building one), it
  reuses the existing **Generated Class** reference instead of recursing further. One
  **Generated Class** per unique **Descriptor** in the tree, regardless of reference
  count.
- For **self-recursion**, the emitted constructor assigns `self` to the nested-Association
  ivar:

  ```ruby
  class CommentSerializer_JSON
    def initialize(descriptor:)
      @replies_serializer = self   # self-recursion detected at Compile
    end
  end
  ```

- For **mutual recursion**, the emitted constructors use the same build-time identity
  cache threaded through the recursive `.new` calls, so each unique **Descriptor** in
  the cycle produces exactly one **Generated Class** instance.

**Runtime** has no cycle detection on the **Record** graph. If the data itself is a
cycle (e.g., a comment whose replies include itself via bad data), serialization
recurses until the stack blows. Adding runtime depth-tracking would cost on the hot
path; keeping the record graph acyclic is the caller's contract.

Compile-time cycle handling (via the identity cache) is unrelated and always on.

## Record-access strategy

**Compile** emits different code depending on whether the **Descriptor**'s **Model** field
is set.

### Generic path: `model: nil`

One `_write_one` (JSON mode) / `_to_hash` (Hash mode) is emitted. Its body branches once
on the **Record** shape, with both field-emit shapes inlined under the branch arms:

```ruby
# Simplified: the per-Field `if (m0 & bit) == 0` bitmask guards are omitted.
def _write_one(record, writer, context, scope, filters)
  if record.is_a?(Hash)
    writer.push_object
    writer.push_value(record["id"], "id")
    writer.push_value(record["title"], "title")
    # ...
    writer.pop
  else
    writer.push_object
    writer.push_value(record.id, "id")
    writer.push_value(record.title, "title")
    # ...
    writer.pop
  end
end
```

- One shape branch per `_write_one` entry, not per **Attribute**.
- Each branch arm is monomorphic end-to-end: every `record["id"]` call site in the Hash
  arm sees a single receiver class; same for `record.id` call sites in the method arm.
  The inline caches never see a mixed receiver.
- Inlining both arms (rather than dispatching to per-shape `_write_one_hash` /
  `_write_one_object` helpers) saves a method call per record, measurable on
  association-heavy single-record serialization.
- The method arm uses method dispatch and works for ActiveRecord models, plain Ruby
  objects, anything responding to the **Source** method.

Above `FUSED_DISPATCH_MAX_FIELDS` (64) **Fields**, the emit reverts to a dispatcher +
per-shape-helper split: `_write_one` branches on the **Record** shape and delegates to
`_write_one_hash` / `_write_one_object` (`_to_hash_hash` / `_to_hash_object` in Hash
mode), each helper carrying one field-emit body: same bytes per body as the fused arms,
only the wrapping differs. Fusion measured faster at every tested width under YJIT (lazy
basic-block versioning compiles only the executed arm), but it doubles the method's
source; the split above this width trades the small dispatch saving for halved
per-method source: insurance for method-granular JITs (ZJIT compiles whole methods) and
bounded code-region growth across apps with hundreds of **Generated Classes**.

### Specialized path: `model:` set (ActiveRecord)

When **Model** is an ActiveRecord class, **Compile** introspects it at compile time and
classifies every **Attribute** via a three-step rule:

1. **Column-backed** (name appears in `Model.columns_hash`) with AR's own auto-generated
   reader → emit `record._read_attribute("title")`. This is the fastest access form on
   Ruby 4 + YJIT + AR 8.1 by a wide margin (1 alloc/call), and the `_read_attribute` call
   dispatches through AR's type-cast path so enum columns correctly return mapped labels.
2. **Else, instance method exists** (name appears in `Model.instance_methods`, including a
   user-overridden column reader) → emit `record.title` method dispatch. When the name is
   not an attribute or alias the **Model** declares (for example a SELECT alias that
   shares a name with an association reader), the emit reads the loaded attribute first:
   `record._has_attribute?("x") ? record._read_attribute("x") : record.x`.
3. **Else** → raise `UnknownSourceError` at **Compile** time with a message naming the
   missing attribute and the class.

Per-column fast paths sit on top of the classification, in the sinks: JSON-typed columns
emit wire format (see [config.md](config.md) `json_column_emit`), datetime columns splice the
raw database string into ISO-8601 (`DateTimeFormat`, reusing a fiber-local scratch buffer in
JSON mode) instead of building a `Time`, date columns validate and pass through the raw
`"YYYY-MM-DD"` string (`DateFormat`) instead of building a `Date`, and Hash mode skips the
`cast_datetime` wrapper for column types whose cast value cannot change
(`AccessClassifier::PLAIN_TYPES`).

#### Overrides are honored

If a user defines `def title; super.upcase; end` on a model whose `title` is a column, the
classifier detects that the reader's owner is not AR's `GeneratedAttributeMethods` module
and emits method dispatch: the override runs, exactly as it would on the generic path.
The **Model** field is a compiler hint, never a semantic switch: a specialized body must
stay observably identical to the generic body for the same records.

STI hierarchies specialize per concrete class: each class gets its own **Descriptor** and
Generated Class, so a subclass override affects only that subclass's compile.

#### AR `alias_attribute` resolves transparently

`alias_attribute :full_name, :name` on a model installs an alias-reader method on the
model's `GeneratedAttributeMethods` at class-definition time. An **Attribute** whose
`source` is the alias falls to step 2 (the alias isn't in `columns_hash`, but the method
is defined) and emits `record.full_name` method dispatch, which resolves through AR's alias
to the underlying column. No alias-specific handling is needed, normal method dispatch
does the work. (This is distinct from the serializer-level output-key rename, which the
`Attribute(name:, source:)` split already expresses.)

#### Other specialized-path invariants

- No Hash-access branch: **Model** implies the **Records** are instances of that class
  (or its subclasses).
- Constraint: the **Model** class must be loaded at **Compile** time (usually true in
  Rails boot order; flag loudly if a class isn't loadable).
- AR attribute methods are generated lazily. **Compile** calls `Model.define_attribute_methods`
  defensively before introspecting so steps 1–3 see a fully-populated method table. The call
  is idempotent.

### Several record classes behind one association

When an **Association**'s source returns records of more than one class, `variants` carries
one specialized child **Descriptor** per class. The emitted nested write is a `case`/`when`
with one arm per variant (most derived class first), each arm re-checking `instance_of?`,
and the plain `descriptor` body as the `else`.

### Guarded Model

With `Config#guarded_model`, the specialized entry opens with
`return _generic_write_one(...) unless record.instance_of?(::Model)` (`_generic_to_hash` in
Hash mode), and a generic twin of the body is emitted next to it. See
[config.md](config.md) and [auto-specialization.md](auto-specialization.md).

### Non-AR class in `model`

If the **Model** isn't ActiveRecord, **Compile** falls back to `record.foo` method
dispatch. No Hash-access branch is emitted (the contract is still "**Records** are
instances of this class").

## Constructor of the Generated Class

The **Generated Class** is built with one required kwarg:

```ruby
klass.new(descriptor:)
```

(A class that is part of a **Recursive Descriptor** cycle also accepts a private
`_construct_cache:` kwarg, which the parent constructors thread through the recursive
`.new` calls.)

The constructor reads every **Callable** from the **Descriptor** into a named ivar, and
instantiates every nested **Generated Class** with its corresponding sub-**Descriptor**
(one instance per `Association#variants` entry too, each in its own ivar).

This is the same shape in both in-memory compiled form and **Dump**ed form, one code path
in the **Generator**, no divergence between the two.

## What Compile does internally

1. Validate the **Descriptor** tree: callable arity, source resolution on a **Model**, name
   uniqueness (`Validators::Validator`). `output` must be `:json` or `:hash`.
2. If **Model** is set, introspect the class for specialized-path classification.
3. Ask the **Generator** for source code for the whole tree, children before parents. Each class gets the public entries plus
   `_write_one` (JSON mode) / `_to_hash` (Hash mode) and `_release`
   (see [generated-class.md](generated-class.md)).
4. Inject the source into a fresh anonymous class via Ruby's standard class-level source
   injection API, with a synthetic path for backtraces. See [code-generation.md](code-generation.md).
5. Walk the tree depth-first, registering each unique **Descriptor**'s class in the
   identity-keyed cache (a back edge finds the in-progress class and stops).
6. Return the root class.

No side effects beyond class creation; no registration in any global registry.
