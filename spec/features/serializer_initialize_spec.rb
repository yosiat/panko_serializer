# frozen_string_literal: true

require "spec_helper"

# Method attributes run on an instance Panko builds itself, not on the one the caller built.
describe "A serializer's own initialize" do
  let(:post_class) { Struct.new(:id, :author, :comments) }
  let(:author_class) { Struct.new(:id) }
  let(:post) { post_class.new(1) }

  def serialize_all_ways(serializer_class, record)
    [
      serializer_class.new.serialize(record),
      Oj.load(serializer_class.new.serialize_to_json(record)),
      Panko::ArraySerializer.new([record], each_serializer: serializer_class).to_a.first
    ]
  end

  it "runs on the instance that calls method attributes" do
    stub_const("InitializedSerializer", Class.new(Panko::Serializer) do
      attributes :id, :label

      def initialize(options = {})
        super
        @prefix = "Post"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(InitializedSerializer, post)).to all(eq("id" => 1, "label" => "Post 1"))
  end

  # The shape of memoizing gems such as memo_wise.
  it "runs a prepended initialize, so its state starts clean on every call" do
    stub_const("MemoizingSerializer", Class.new(Panko::Serializer) do
      prepend(Module.new do
        def initialize(*, **)
          @memo = {}
          super
        end
      end)

      attributes :id, :label

      def label
        @memo[:label] ||= "Post #{object.id}"
      end
    end)
    serialize_all_ways(MemoizingSerializer, post)

    expect(serialize_all_ways(MemoizingSerializer, post_class.new(2))).to all(eq("id" => 2, "label" => "Post 2"))
  end

  it "runs an initialize from an included module" do
    prefixed = Module.new do
      def initialize(*)
        super
        @prefix = "Post"
      end
    end
    stub_const("ModuleInitializedSerializer", Class.new(Panko::Serializer) do
      include prefixed

      attributes :label

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(ModuleInitializedSerializer, post)).to all(eq("label" => "Post 1"))
  end

  it "runs an initialize inherited from a parent serializer" do
    stub_const("PrefixedSerializer", Class.new(Panko::Serializer) do
      def initialize(options = {})
        super
        @prefix = "Post"
      end
    end)
    stub_const("InheritingSerializer", Class.new(PrefixedSerializer) do
      attributes :label

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(InheritingSerializer, post)).to all(eq("label" => "Post 1"))
  end

  it "passes an empty Hash to an initialize that requires its options" do
    stub_const("OptionsSerializer", Class.new(Panko::Serializer) do
      attributes :seen

      def initialize(options)
        super
        options[:default] ||= "set"
        @seen = options.keys
      end

      def seen
        @seen.map(&:to_s)
      end
    end)

    expect(OptionsSerializer.new({context: {a: 1}}).serialize(post)).to eq("seen" => ["default"])
  end

  it "passes an empty Hash when only the arguments after the options are optional" do
    stub_const("OptionalFlagSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(options, flag = "flag")
        super(options)
        @prefix = "#{options.class} #{flag}"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)
    stub_const("OptionalKeywordSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(options, prefix: "Post")
        super(options)
        @prefix = "#{options.class} #{prefix}"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(OptionalFlagSerializer.new({}).serialize(post)).to eq("label" => "Hash flag 1")
    expect(OptionalKeywordSerializer.new({}).serialize(post)).to eq("label" => "Hash Post 1")
  end

  it "passes an empty Hash when only Panko builds the serializer" do
    stub_const("RequiredOptionsSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(options)
        super
        @prefix = "Post"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)
    stub_const("RequiredOptionsParentSerializer", Class.new(Panko::Serializer) do
      has_one :author, serializer: RequiredOptionsSerializer
    end)

    expect(Panko::ArraySerializer.new([post], each_serializer: RequiredOptionsSerializer).to_a)
      .to eq([{"label" => "Post 1"}])
    expect(RequiredOptionsParentSerializer.new.serialize(post_class.new(1, author_class.new(2))))
      .to eq("author" => {"label" => "Post 2"})
  end

  it "raises for an initialize that needs values Panko does not have" do
    stub_const("TwoArgumentsSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(first, second)
        super()
        @prefix = "#{first} #{second}"
      end

      def label
        @prefix
      end
    end)
    stub_const("RequiredKeywordSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(prefix:)
        super()
        @prefix = prefix
      end

      def label
        @prefix
      end
    end)

    expect { TwoArgumentsSerializer.new("a", "b").serialize(post) }.to raise_error(ArgumentError)
    expect { RequiredKeywordSerializer.new(prefix: "a").serialize(post) }.to raise_error(ArgumentError)
  end

  # memo_wise prepends an initialize like this one.
  it "passes an empty Hash to a required-options initialize behind a prepended one" do
    stub_const("PrependedOptionsSerializer", Class.new(Panko::Serializer) do
      prepend(Module.new do
        def initialize(...)
          @memo = {}
          super
        end
      end)

      attributes :label

      def initialize(options)
        super
        @prefix = "Post"
      end

      def label
        @memo[:label] ||= "#{@prefix} #{object.id}"
      end
    end)

    expect(PrependedOptionsSerializer.new({}).serialize(post)).to eq("label" => "Post 1")
    expect(PrependedOptionsSerializer.new({}).serialize(post_class.new(2))).to eq("label" => "Post 2")
  end

  it "runs an initialize that takes no arguments" do
    stub_const("NoArgumentsSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize
        super
        @prefix = "Post"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(NoArgumentsSerializer, post)).to all(eq("label" => "Post 1"))
  end

  it "runs an initialize that takes named keywords, with their defaults" do
    stub_const("NamedKeywordsSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(prefix: "Post")
        super()
        @prefix = prefix
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(NamedKeywordsSerializer, post)).to all(eq("label" => "Post 1"))
  end

  it "runs an initialize that takes only keywords" do
    stub_const("KeywordsSerializer", Class.new(Panko::Serializer) do
      attributes :label

      def initialize(**options)
        super
        @prefix = "Post"
      end

      def label
        "#{@prefix} #{object.id}"
      end
    end)

    expect(serialize_all_ways(KeywordsSerializer, post)).to all(eq("label" => "Post 1"))
  end

  it "runs once per serializer per call, not once per record" do
    calls = []
    stub_const("CountedAuthorSerializer", Class.new(Panko::Serializer) do
      attributes :label

      define_method(:initialize) do |options = {}|
        super(options)
        calls << :built
      end

      def label
        "Author #{object.id}"
      end
    end)
    stub_const("CountedPostSerializer", Class.new(Panko::Serializer) do
      has_many :comments, each_serializer: CountedAuthorSerializer
    end)
    record = post_class.new(1, nil, [author_class.new(1), author_class.new(2)])
    serializer = CountedPostSerializer.new
    serializer.serialize(record)
    calls.clear

    serializer.serialize(record)

    expect(calls).to eq([:built])
  end

  # A serializer without method attributes never needed a second instance, so an +initialize+
  # with required arguments keeps working.
  it "runs only on the caller's instance when there are no method attributes" do
    calls = []
    stub_const("PlainInitializedSerializer", Class.new(Panko::Serializer) do
      attributes :id

      define_method(:initialize) do |first, second|
        super()
        calls << [first, second]
      end
    end)

    expect(PlainInitializedSerializer.new(1, 2).serialize(post)).to eq("id" => 1)
    expect(calls).to eq([[1, 2]])
  end

  context "with associations" do
    before do
      stub_const("InitializedAuthorSerializer", Class.new(Panko::Serializer) do
        attributes :label

        def initialize(options = {})
          super
          @prefix = "Author"
        end

        def label
          "#{@prefix} #{object.id}"
        end
      end)
    end

    it "runs on child serializers, and cannot overwrite the generated ivars" do
      stub_const("ClobberingPostSerializer", Class.new(Panko::Serializer) do
        attributes :label
        has_one :author, serializer: InitializedAuthorSerializer, if: ->(_record, _context) { true }
        has_many :comments, each_serializer: InitializedAuthorSerializer

        def initialize(options = {})
          super
          @child_0 = @child_1 = @cb_if_0 = :clobbered
        end

        def label
          "Post #{object.id}"
        end
      end)
      record = post_class.new(1, author_class.new(2), [author_class.new(3)])

      expect(serialize_all_ways(ClobberingPostSerializer, record)).to all(eq(
        "label" => "Post 1",
        "author" => {"label" => "Author 2"},
        "comments" => [{"label" => "Author 3"}]
      ))
    end

    it "runs on a child serializer of the same class" do
      stub_const("NodeSerializer", Class.new(Panko::Serializer) do
        attributes :label

        def initialize(options = {})
          super
          @prefix = "Node"
        end

        def label
          "#{@prefix} #{object.id}"
        end
      end)
      NodeSerializer.has_one :author, serializer: NodeSerializer
      record = post_class.new(1, post_class.new(2))

      expect(serialize_all_ways(NodeSerializer, record)).to all(include(
        "label" => "Node 1",
        "author" => include("label" => "Node 2")
      ))
    end

    it "runs on the specialized serializers of ActiveRecord records" do
      Temping.create(:init_shelf) do
        with_columns do |t|
          t.string :name
        end
      end
      Temping.create(:init_book) do
        with_columns do |t|
          t.string :title
          t.bigint :init_shelf_id
        end
      end
      InitShelf.has_many :init_books
      stub_const("InitShelfSerializer", Class.new(Panko::Serializer) do
        attributes :name
        has_many :init_books, serializer: InitializedAuthorSerializer
      end)
      shelf = InitShelf.create!(name: "a")
      book = shelf.init_books.create!(title: "b")

      expect(serialize_all_ways(InitShelfSerializer, shelf))
        .to all(eq("name" => "a", "init_books" => [{"label" => "Author #{book.id}"}]))
    end
  end
end
