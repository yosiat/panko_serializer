# frozen_string_literal: true

require "spec_helper"

describe "Serializer instance pooling" do
  let(:name) { "Jane Doe" }
  let(:address) { "1 Infinite Loop" }
  let(:other_name) { "John Smith" }
  let(:foo) { Foo.create(name: name, address: address).reload }
  let(:other_foo) { Foo.create(name: other_name, address: address).reload }

  before do
    Temping.create(:foo) do
      with_columns do |t|
        t.string :name
        t.string :address
      end
    end
  end

  let(:serializer_class) do
    stub_const("PooledFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :address
    end)
  end

  # Auto-specialization routes Foo records to Foo's variant pool, so the
  # pooled instance lives there rather than in the base pool.
  def pooled_stack(klass)
    Panko::CodeGen::SerializerCache.variant_pool(klass, :json, Foo).stack
  end

  it "reuses one generated instance across sequential serializes on a thread" do
    serializer_class.new.serialize_to_json(foo)
    first_pooled = pooled_stack(serializer_class).last

    serializer_class.new.serialize_to_json(foo)

    expect(pooled_stack(serializer_class).last).to be(first_pooled)
    expect(pooled_stack(serializer_class).size).to eq(1)
  end

  it "keeps no instance of a serializer with a method attribute" do
    stub_const("MethodFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :shouted_name

      def shouted_name
        object.name.upcase
      end
    end)

    MethodFooSerializer.new.serialize_to_json(foo)

    expect(pooled_stack(MethodFooSerializer)).to be_empty
  end

  it "keeps no instance when only a nested serializer has a method attribute" do
    stub_const("MethodLeafSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def label = "leaf"
    end)
    stub_const("MiddleSerializer", Class.new(Panko::Serializer) do
      has_one :leaf, serializer: MethodLeafSerializer
    end)
    stub_const("RootSerializer", Class.new(Panko::Serializer) do
      has_many :middles, serializer: MiddleSerializer
    end)

    json = RootSerializer.new.serialize_to_json({"middles" => [{"leaf" => {}}]})

    expect(Oj.load(json)).to eq("middles" => [{"leaf" => {"label" => "leaf"}}])
    expect(Panko::CodeGen::SerializerCache.instance_pool(RootSerializer, :json).stack).to be_empty
  end

  it "gives a reentrant serialize its own instance when a method attribute reenters" do
    reentrant_output = nil
    stub_const("ReentrantFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :nested

      define_method(:nested) do
        reentrant_output = Oj.load(ReentrantFooSerializer.new(except: [:nested]).serialize_to_json(object))
        object.name
      end
    end)

    result = Oj.load(ReentrantFooSerializer.new.serialize_to_json(foo))

    expect(result).to eq("name" => name, "nested" => name)
    expect(reentrant_output).to eq("name" => name)
  end

  it "builds a second pooled instance when an if: guard reenters the same serializer" do
    plain = serializer_class
    inner = foo
    outer = other_foo
    stub_const("GuardedFooSerializer", Class.new(plain) do
      has_one :itself, serializer: plain, if: ->(record, _context) {
        GuardedFooSerializer.new.serialize_to_json(inner) if record.equal?(outer)
        false
      }
    end)

    result = Oj.load(GuardedFooSerializer.new.serialize_to_json(outer))

    expect(result).to eq("name" => other_name, "address" => address)
    expect(pooled_stack(GuardedFooSerializer).size).to eq(2)
  end

  it "returns the instance to the pool when serialization raises" do
    stub_const("RaisingFooSerializer", Class.new(serializer_class) do
      has_one :itself, serializer: PooledFooSerializer, if: ->(_record, context) {
        raise "mid-serialize failure" if context
        false
      }
    end)

    expect { RaisingFooSerializer.new(context: :raise).serialize_to_json(foo) }
      .to raise_error(RuntimeError, /mid-serialize/)

    expect(pooled_stack(RaisingFooSerializer).size).to eq(1)
    recovered = Oj.load(RaisingFooSerializer.new.serialize_to_json(foo))
    expect(recovered).to eq("name" => name, "address" => address)
  end

  it "honors a filters_for defined after the class has already serialized" do
    unfiltered = Oj.load(serializer_class.new.serialize_to_json(foo))
    expect(unfiltered).to eq("name" => name, "address" => address)

    def serializer_class.filters_for(_context, _scope)
      {only: [:name]}
    end

    filtered = Oj.load(serializer_class.new.serialize_to_json(other_foo))
    expect(filtered).to eq("name" => other_name)
  end
end
