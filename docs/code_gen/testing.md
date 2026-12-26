# Testing strategy

How the library is tested. Terms in bold are defined in
[UBIQUITOUS_LANGUAGE.md](UBIQUITOUS_LANGUAGE.md).

## Framework

RSpec. Tests follow **Arrange-Act-Assert**; arrange must be minimal. If repeated
fixture-building code starts dominating a spec, extract to a support helper (e.g.,
a file under `spec/code_gen/support/`), not FactoryBot. The "few lines of setup" shape is
part of the test's readability.

## Two spec lanes

The repo has two spec suites with separate `spec_helper.rb`s, run as separate invocations
under an Appraisal gemfile (never in one bare `rspec` sweep, the helpers conflict):

- `spec/features`, `spec/unit` (Panko's DSL and runtime seam, e.g.
  `spec/unit/code_gen/{descriptor_builder_specialize,filter_adapter,serializer_cache}_spec.rb`):
  `rake spec`.
- `spec/code_gen` (the engine, this document): `rake spec_code_gen`, which loads
  `spec/code_gen/spec_helper.rb` explicitly. A bare `require "spec_helper"` inside
  `spec/code_gen` resolves to that helper because it prepends its own directory to
  `$LOAD_PATH`.

`rake` (the default task) runs both lanes. The rest of this document covers the
`spec/code_gen` lane.

## Test tiers

Five tiers, ordered by abstraction level:

| Tier                    | What it tests                                                           | Where it lives                      |
| ----------------------- | ----------------------------------------------------------------------- | ----------------------------------- |
| **CodeBuilder**         | Pure string/indent accumulator. No domain types.                        | `spec/code_gen/code_builder_spec.rb`         |
| **Validators**          | Behavior of each validation rule; error hierarchy.                      | `spec/code_gen/validators/*_spec.rb`         |
| **Snapshot**            | **Generator** / **Dump** byte-emit matches committed fixture `.rb` files. | `spec/code_gen/generators/snapshot_spec.rb`  |
| **Feature**             | End-to-end serialization behavior against records.                      | `spec/code_gen/features/*_spec.rb`           |
| **Compile-time errors** | `DescriptorError`, `CompileError` subclasses surface correctly.         | `spec/code_gen/compile_errors_spec.rb`       |

### What we deliberately are not doing

- **No per-emitter snapshot tests.** Full-class snapshots cover the same ground with less
  brittleness. Per-emitter snapshots amplify change-churn (a whitespace tweak breaks 20
  files) and pin implementation, not behavior.
- **No grep-style structural assertions on emitted source.** `expect(source).to include("_read_attribute")`
  fails on "different" not "broken"; it pins implementation, not behavior. Where emit
  choice has an observable behavioral consequence: e.g., the specialized path bypasses
  reader overrides, test that behavior directly. Where it doesn't, the full-class
  snapshot is the only honest place to pin it.

## Snapshot infrastructure

### Mechanism: hand-rolled

Hand-rolled custom matcher, not `rspec-snapshot`. Rationale: the snapshot artifacts are
**shipped Ruby source**: runnable `.rb` files produced by **Dump**. The contract requires
them byte-identical to what **Compiler** feeds to `module_eval`. Storing them as committed
`.rb` files (rather than `rspec-snapshot`'s `.snap` blobs) gives:

- PR reviewers read real Ruby, not opaque snapshot framing.
- One source of truth: the snapshot file *is* the **Dump** output.
- **Dump**-output verification and **Generator**-output verification become the same
  assertion.

### Matcher API

```ruby
expect(actual_source).to match_snapshot("shallow_generic_json.rb")
```

~30 lines in `spec/code_gen/support/snapshot_matcher.rb`. Mismatches delegate formatting to
`RSpec::Expectations.differ` for multi-line diff output.

### Disk layout

Representative shape (the directory itself is the source of truth, busy dirs are
elided with `…`):

```
spec/code_gen/
  spec_helper.rb
  code_builder_spec.rb                         # tier: CodeBuilder
  compile_errors_spec.rb                       # tier: compile-time errors
  config_spec.rb                               # Config coercion / defaults
  datetime_format_spec.rb, cast_datetime_spec.rb   # datetime String → ISO-8601 splicer
  filter_spec.rb                               # Filter.wrap + Indexed representation
  writers_pool_spec.rb                         # WritersPool backends

  validators/                                  # tier: validators, one spec per rule
    name_uniqueness_spec.rb
    source_resolution_spec.rb
    callable_arity_spec.rb

  active_record/                               # AR helpers
    access_classifier_spec.rb

  generators/                                  # tier: snapshot + per-emitter unit specs
    snapshot_spec.rb                           # iterates FIXTURES × MODES
    generated_names_spec.rb, sink_contract_spec.rb, guarded_model_emit_spec.rb, …

  features/                                    # tier: feature (end-to-end)
    descriptors/                               # one file per canonical Descriptor (record-shape coverage)
      shallow_generic_spec.rb                  # compiles fresh, never loads snapshots
      shallow_specialized_spec.rb, nested_composition_spec.rb
      recursive_self_spec.rb, recursive_mutual_spec.rb, sti_specialized_spec.rb
      config/                                  # config-isolation Descriptors sub-family
        config_null_for_has_one_off_spec.rb
        config_hash_record_key_symbol_spec.rb, config_hash_output_key_symbol_spec.rb
    concerns/                                  # cross-cutting behavioral specs
      filter_spec.rb, skip_spec.rb, association_if_spec.rb, association_variants_spec.rb
      root_key_spec.rb, scope_spec.rb
      parent_class_dispatch_spec.rb, writer_pool_spec.rb
    dump_fan_out_spec.rb, dump_flat_spec.rb, dump_loads_and_runs_spec.rb
    json_column_emit_spec.rb, source_location_spec.rb

  benchmarks/harness_spec.rb                   # benchmark harness self-tests

  fixtures/
    descriptors/                               # Ruby modules, each exports DESCRIPTOR, CONFIG, MODES,
      shallow_generic.rb, shallow_specialized.rb, …   # sanity_record, expected_output(mode);
      parent_class_*.rb, scope_threading.rb           # the snapshot spec requires each by name
      config/                                         # one config field flipped per fixture
    generated/                                 # committed snapshot files, each a runnable Generated Class
      shallow_generic_json.rb, shallow_generic_hash.rb, …

  support/
    snapshot_matcher.rb, base_serializer.rb
    schema.rb, models.rb
```

`spec/code_gen/spec_helper.rb` unshifts `spec/code_gen/fixtures/generated` and `spec/code_gen/fixtures/descriptors`
onto `$LOAD_PATH`, so specs use `require "shallow_generic_json"` instead of path-relative
requires. Decouples spec-file location from fixture location.

### Update workflow

Strict: fail on missing. Two write modes for creation/regeneration:

| Env var                       | Behavior                                              |
| ----------------------------- | ----------------------------------------------------- |
| *(unset)*                     | Compare only. Fail on missing, fail on diff.          |
| `UPDATE_SNAPSHOTS=missing`    | Write missing files. **Never overwrites existing.**   |
| `UPDATE_SNAPSHOTS=1`          | Write missing + overwrite existing diffs.             |

Run it as `UPDATE_SNAPSHOTS=missing bundle exec rspec --require ./spec/code_gen/spec_helper
spec/code_gen/generators/snapshot_spec.rb` under an Appraisal gemfile. There are no rake
wrappers.

The `missing` mode preserves the "review the diff on PR" discipline when adding a new
fixture: the snapshot for the new fixture can be created, but an unrelated emitter drift
in the same branch can't be silently absorbed.

Auto-creation without the env var is explicitly rejected: it's how snapshot tests rot
(first run silently commits garbage, test becomes self-fulfilling).

Orphan detection (snapshot files with no corresponding spec) is deferred. Add a rake lint
task if it becomes a problem.

### Three tests per (fixture, mode)

For each fixture and each of its **Output Modes**:

1. **Generator emit matches snapshot**: `Generator#emit` produces bytes equal to the
   on-disk `.rb` file.
2. **Dump write matches snapshot**: `Panko::CodeGen.dump(...)` writes a file whose
   bytes equal the snapshot.
3. **Snapshot file loads and runs**: `require` the snapshot file, instantiate the
   **Generated Class**, pass a hardcoded `sanity_record`, compare output to a hardcoded
   `expected_output`.

Together, (1) and (2) mechanically verify the **Compiler ≡ Dump byte-identical** contract:
both materialization paths hit the same on-disk artifact; divergence breaks a test. (3)
prevents regressions where the committed snapshot is bytes that no longer form valid
Ruby, or silently drops a field.

No separate parity spec is needed.

## Canonical snapshot corpus

The corpus lives under `spec/code_gen/fixtures/descriptors/` (one Ruby module per fixture)
and `spec/code_gen/fixtures/generated/` (the committed snapshot per fixture × mode). The
tables below describe the **core** shapes; the corpus has since grown to also cover
`parent_class` dispatch, `scope` threading, and the `json_column_emit` config axes (see
[Additional fixtures](#additional-fixtures) below). The fixtures directory is the source of
truth for the exact set.

### Core emit-shape fixtures (both `:json` and `:hash`)

| # | Name                  | Shape                                                                                                                                | Pins                                                                                                 |
| - | --------------------- | ------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------- |
| 1 | `shallow_generic`     | `model: nil`, 2 Attributes                                                                                                          | Fused generic `_write_one` / `_to_hash`: one `is_a?(Hash)` branch, both field-emit arms inline, default string-key Hash lookup. |
| 2 | `shallow_specialized` | `model: Post`. 3 column-backed Attributes. MethodAttributes arity 0, 1 (SKIP), 2.                    | Specialized classification, arity-specialized emit, SKIP identity-compare, Callable ivar hoisting.  |
| 3 | `nested_composition`  | Post → `has_one :author`, `has_many :comments`. Author with `if: ->(r, c) { ... }`.                                                  | Composition constructor wiring, default `null_for_missing_has_one: true` emit, has_many iteration, Association-`if:` emit, filter threading. |
| 4 | `recursive_self`      | Comment with `has_many :replies` → same Comment Descriptor.                                                                          | Self-ref short-circuit: `@replies_serializer = self`.                                                |
| 5 | `recursive_mutual`    | Folder → Item → Folder cycle.                                                                                                        | Identity-cache threading at construction, one instance per unique Descriptor in the cycle.          |
| 6 | `sti_specialized`     | `model: Car`, `Car < Vehicle`. `vin` column-backed via the reader inherited from the `Vehicle` STI base; `make` overridden on `Car`, so downgraded to method dispatch. | Access-form classification under an STI subclass, inherited column reader vs honored reader override. |

### Config-isolation fixtures

One config field flipped per fixture; each owns a minimal dedicated **Descriptor** not
shared with #1–#6, so core-fixture churn doesn't cascade into config snapshots.

| #  | Name                            | Descriptor                                                             | Config flip                       | Mode  | Pins                                            |
| -- | ------------------------------- | ---------------------------------------------------------------------- | --------------------------------- | ----- | ----------------------------------------------- |
| 7  | `config_root_key_on`            | `model: nil`, 1 Attribute                                             | `supports_root_key: true`         | JSON  | `root_key:` kwarg + wrap emit.                  |
| 8  | `config_null_for_has_one_off`   | `model: nil`, 1 Attribute, 1 `has_one` to a minimal inner Descriptor  | `null_for_missing_has_one: false` | JSON  | Omit-key-when-nil branch of has_one emit.       |
| 9  | `config_hash_record_key_symbol` | `model: nil`, 2 Attributes                                            | `hash_record_key_type: :symbol`   | JSON  | Symbol-key lookup in `_write_one`'s Hash arm.   |
| 10 | `config_hash_output_key_symbol` | `model: nil`, 2 Attributes                                            | `hash_output_key_type: :symbol`   | Hash  | Symbol-key output emit in Hash mode.            |

### Additional fixtures

Beyond the core set, the corpus also carries fixtures for the features that landed after
the initial split: each pins the emit at the snapshot tier and drives a matching feature
spec:

- **`parent_class_generic` / `parent_class_specialized`**:
  the `parent_class` dispatch shape (Symbol-body Method Attributes, per-record ivar writes).
- **`scope_threading`**: `scope` threaded positionally through Composition and recursion.
- **`config_json_column_wire_format` / `_html_safe` / `_generic_fallthrough` /
  `_non_json_specialized`**: the `json_column_emit` config axis.

### Fixture module shape

```ruby
# spec/code_gen/fixtures/descriptors/shallow_generic.rb
module Fixtures
  module ShallowGeneric
    CONFIG     = Panko::CodeGen::Config.new
    DESCRIPTOR = Panko::CodeGen::Descriptor.new(
      name: "ShallowGenericSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id,    source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title),
      ],
      method_attributes: [],
      associations: [],
    )
    MODES = %i[json hash]

    def self.sanity_record
      {"id" => 1, "title" => "hi"}
    end

    def self.expected_output(mode)
      case mode
      when :json then '{"id":1,"title":"hi"}'
      when :hash then {"id" => 1, "title" => "hi"}
      end
    end
  end
end
```

Each fixture's `Descriptor#name` must be globally unique, since the snapshot tier requires the
file, so every **Generated Class** name (`ShallowGenericSerializer_JSON`) lands in the
top-level namespace. Convention-enforced; collisions break loudly at load time.

## Feature-test environment

### Real ActiveRecord + in-memory sqlite

```ruby
# spec/code_gen/spec_helper.rb
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
require_relative "support/schema"
require_relative "support/models"
```

Rationale:

- The library depends on real AR semantics: `_read_attribute`, `columns_hash`,
  `define_attribute_methods`. Mocking AR would reintroduce the bug class that using real
  AR guards against.
- sqlite-in-memory is zero-config, fast everywhere CI runs, and the library doesn't test
  SQL semantics: it tests AR-object-access.

**Future: DB matrix in CI.** A matrix run across mysql/postgres adapters may be added to
verify `_read_attribute` behavior across DBs: not yet done. When added, schema definitions stay
portable or the schema file gates per-adapter.

### Schema and model classes

- `spec/code_gen/support/schema.rb`: single `ActiveRecord::Schema.define` block for all tables.
- `spec/code_gen/support/models.rb`: all AR classes (`Post`, `Comment`, `Author`, `Vehicle`,
  `Car`, `Folder`, `Item`).

### Isolation: transactional rollback per test

```ruby
config.around(:each) do |example|
  ActiveRecord::Base.transaction do
    example.run
    raise ActiveRecord::Rollback
  end
end
```

No DatabaseCleaner dependency. `use_transactional_fixtures` pattern, without Rails.

### Fixture data creation: inline `create!`, no FactoryBot

- Small number of model classes, few columns each.
- Inline data keeps tests self-documenting: the test shows exactly what it serializes.
- No extra dependency.

**Minimal-arrange principle.** If repeated arrange blocks start dominating feature specs,
extract to a utility module under `spec/code_gen/support/`, not
FactoryBot. The AAA flow expects arrange to be brief; when it isn't, the pressure is
toward helper extraction, not tooling replacement.

### Record-shape coverage

Only fixtures with `model: nil` exercise non-AR records, the specialized path contract
assumes **Records** are AR instances of declared classes.

| Fixture family                         | Record shapes exercised in features            |
| -------------------------------------- | ---------------------------------------------- |
| Specialized (#2, #3 w/ AR assocs, #6)  | AR instances only                              |
| Generic (#1, #7, #8, #10)              | Hash (string keys) + PORO via `Struct`         |
| Generic + symbol config (#9)           | Hash (symbol keys) + PORO via `Struct`         |

PORO coverage uses `Struct.new(...).new(...)`: the minimum-viable record that responds
only to the named methods. Proves no hidden AR-ness dependency on the generic path.

## Feature-test organization

Feature specs live under `spec/code_gen/features/` in two parallel subtrees:

- **`spec/code_gen/features/descriptors/`**: one file per canonical **Descriptor** (see
  [Canonical snapshot corpus](#canonical-snapshot-corpus) above). Each file's job is
  **record-shape coverage**: compile the fixture fresh (never load the snapshot file) and
  exercise it against the shapes listed in the [Record-shape coverage](#record-shape-coverage)
  table. Config-isolation fixtures are grouped under `config/`.
- **`spec/code_gen/features/concerns/`**: one file per cross-cutting behavior:
  `filter_spec.rb`, `skip_spec.rb`, `association_if_spec.rb`, `root_key_spec.rb`,
  `scope_spec.rb`. Each file tests its contract end-to-end across both **Output Modes**.

The axes are orthogonal: a reader asking "how do filters behave?" finds one file; a
reader asking "what's proven for `shallow_generic`?" finds another. Neither file grows
into the other's job. **Compile-time error specs** live at the top level in
`spec/code_gen/compile_errors_spec.rb`: a separate tier per the [Test tiers](#test-tiers) table,
not under `features/`.

### UL-aligned naming

All test-surface names use the vocabulary from
[UBIQUITOUS_LANGUAGE.md](UBIQUITOUS_LANGUAGE.md):

- Directory names: `descriptors/` (per-**Descriptor** specs), not "fixtures" or "corpus."
- Concern file names: `filter_spec.rb`, `skip_spec.rb`, `association_if_spec.rb`,
  `root_key_spec.rb`, `scope_spec.rb`: each maps 1:1 to a UL term.
- `describe` subjects use the UL concept under test: `describe Filter`, `describe SKIP`,
  `describe "Generated Class for a Descriptor with Associations"`.
- `context` / `it` wording uses UL nouns: `"when the Method Attribute returns SKIP"`,
  `"drops the Association via except: without invoking the if: Callable"`.
- Local and ivar names follow UL: `descriptor`, `record`, `filter`, `context`, `writer`,
  `generated_class`. Never `ser`, `klass`, `object`, or banned aliases.

### JSON/Hash parity: iterated at the describe block

Every concern spec's behavior claim must hold in **both Output Modes**. Parity is
enforced by iterating modes at the top of each `describe` block that needs it:

```ruby
describe "omits the Field when returned from a Method Attribute" do
  %i[json hash].each do |mode|
    context "in #{mode} Output Mode" do
      it "omits the Field"
    end
  end
end
```

- Iteration lives **per describe that needs parity**, not at the file top level.
  File-level wrapping would treat mode as a describe-tree axis (`"JSON mode > Filter > only:"`)
  when it's really an invariant axis.
- Mode-agnostic describe blocks (e.g., `SKIP` singleton identity checks that test the
  constant itself, not serialization) skip the iteration.
- A custom parity matcher (`expect(descriptor).to serialize(record).as(expected)` running
  both modes internally) was considered and deferred: its JSON-parse → Hash equality loses
  byte-order fidelity and masks mode-specific regressions, and the snapshot tier's
  byte-level pinning is a separate line of defense worth preserving here. Revisit if
  parity iteration starts dominating line count.

### What belongs in a spec

One test per behavior, at the lowest tier that catches the break, with the smallest fixture
that shows it. Before adding a test, break the line it guards: if a test already fails, the
new one is a repeat.

The contracts live in the design docs ([filters.md](filters.md), [descriptor.md](descriptor.md),
[generated-class.md](generated-class.md), [errors.md](errors.md)). The specs are the list of
what is covered.

## Recursion tests

Finite data, hand-built. The library contract (see [compilation.md](compilation.md)) is
"caller keeps the **Record** graph acyclic." Runtime cycle detection is explicitly out of
scope.

### `recursive_self`

3-node Comment tree; leaves have empty `replies`:

```ruby
root = Comment.create!(body: "root")
Comment.create!(body: "c1", parent_comment: root)
Comment.create!(body: "c2", parent_comment: root)
# c1 and c2 have no further replies → natural termination
```

### `recursive_mutual`

`Folder → Item → Folder` cycle, 2-deep sample data:

```ruby
inner = Folder.create!(name: "inner")          # no items
root  = Folder.create!(name: "root")
Item.create!(folder: root, subfolder: inner)
# inner has no items → natural termination
```

## Not tested

- **Runtime infinite cycles on the record graph.** The contract is "caller guarantees
  acyclic data." Testing "Ruby's stack overflows" is testing Ruby, not our library. If
  Ruby's stack semantics changed, we wouldn't want to fail, and marking it as our spec
  would imply we'd stabilize it, which we wouldn't. Documented as contract; no spec.
- **Thread-safety beyond the writer pool.** `features/concerns/writer_pool_spec.rb` covers
  concurrent threads, fibers and reentrancy for the pooled **Writer**. Concurrent use of
  the **Generated Class** instance itself has no stress spec: the design pins state to
  method parameters and frozen ivars (see [generated-class.md](generated-class.md)), and
  ad-hoc stress testing would be flaky.
- **Cross-version Rails adapter differences at unit level.** The CI matrix (Ruby 3.4.x ×
  4.0.x × Rails 7.2 / 8.0 / 8.1) runs the entire test suite against every combination, so
  the matrix itself is the adapter verification; no dedicated per-version specs.

## Adjacent docs

- Benchmark harness shape, scenario layout, and regression workflow live in
  [benchmarks.md](benchmarks.md).
- The feature-test coverage matrix for cross-cutting concerns is captured in
  [Feature-test organization](#feature-test-organization) above.
