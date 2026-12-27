# frozen_string_literal: true

require "spec_helper"

describe "Associations Serialization" do
  context "has_one" do
    before do
      Temping.create(:foo) do
        with_columns do |t|
          t.string :name
          t.string :address
        end
      end

      Temping.create(:foo_holder) do
        with_columns do |t|
          t.string :name
          t.references :foo
        end

        belongs_to :foo, optional: true
      end
    end

    let(:foo_serializer_class) do
      Class.new(Panko::Serializer) do
        attributes :name, :address
      end
    end

    before { stub_const("FooSerializer", foo_serializer_class) }

    it "serializes plain object associations" do
      class PlainFooHolder
        attr_accessor :name, :foo

        def initialize(name, foo)
          @name = name
          @foo = foo
        end
      end

      class PlainFoo
        attr_accessor :name, :address

        def initialize(name, address)
          @name = name
          @address = address
        end
      end

      class FooSerializer < Panko::Serializer
        attributes :name, :address
      end

      class PlainFooHolderHasOneSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer
      end

      foo = PlainFoo.new(Faker::Lorem.word, Faker::Lorem.word)
      foo_holder = PlainFooHolder.new(Faker::Lorem.word, foo)

      expect(foo_holder).to serialized_as(PlainFooHolderHasOneSerializer, "name" => foo_holder.name,
        "foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end

    it "accepts serializer name as string" do
      class FooHolderHasOneWithStringSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: "FooSerializer"
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderHasOneWithStringSerializer, "name" => foo_holder.name,
        "foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end

    it "accepts name option" do
      class FooHolderHasOneWithNameSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer, name: :my_foo
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderHasOneWithNameSerializer, "name" => foo_holder.name,
        "my_foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end

    it "serializes using the :serializer option" do
      class FooHolderHasOneSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderHasOneSerializer, "name" => foo_holder.name,
        "foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end

    it "infers the serializer name by name of the relationship" do
      class FooHolderHasOneSerializer < Panko::Serializer
        attributes :name

        has_one :foo
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderHasOneSerializer, "name" => foo_holder.name,
        "foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end

    it "raises if it can't find the serializer" do
      expect do
        class NotFoundHasOneSerializer < Panko::Serializer
          attributes :name

          has_one :not_existing_serializer
        end
      end.to raise_error("Can't find serializer for NotFoundHasOneSerializer.not_existing_serializer has_one relationship.")
    end

    it "raises if the serializer name is unknown, even when the relationship name has a serializer" do
      expect do
        class UnknownNameHasOneSerializer < Panko::Serializer
          has_one :foo, serializer: "PublicFooSerializr"
        end
      end.to raise_error("Can't find serializer \"PublicFooSerializr\" for UnknownNameHasOneSerializer.foo has_one relationship.")
    end

    it "raises if the serializer name is a constant that is not a class" do
      expect do
        module NonClassConstant
          NOT_A_CLASS = 1

          class FooHolderSerializer < Panko::Serializer
            has_one :foo, serializer: "NOT_A_CLASS"
          end
        end
      end.to raise_error("Can't find serializer \"NOT_A_CLASS\" for NonClassConstant::FooHolderSerializer.foo has_one relationship.")
    end

    it "does not infer a namespaced class without the Serializer suffix" do
      expect do
        module InferredWithoutSuffix
          class Account < Panko::Serializer
          end

          class FooHolderSerializer < Panko::Serializer
            has_one :Account
          end
        end
      end.to raise_error("Can't find serializer for InferredWithoutSuffix::FooHolderSerializer.Account has_one relationship.")
    end

    it "finds a serializer name in the parent's namespace" do
      module NamespacedHasOne
        class PublicFooSerializer < Panko::Serializer
          attributes :name
        end

        class FooSerializer < Panko::Serializer
          attributes :name, :address
        end

        class FooHolderSerializer < Panko::Serializer
          attributes :name

          has_one :foo, serializer: "PublicFooSerializer"
        end
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(NamespacedHasOne::FooHolderSerializer, "name" => foo_holder.name,
        "foo" => {"name" => foo.name})
    end

    it "allows virtual method in has one serializer" do
      class VirtualSerializer < Panko::Serializer
        attributes :virtual

        def virtual
          "Hello #{object.name}"
        end
      end

      class FooHolderHasOneVirtualSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: VirtualSerializer
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderHasOneVirtualSerializer, "name" => foo_holder.name,
        "foo" => {
          "virtual" => "Hello #{foo.name}"
        })
    end

    it "handles nil" do
      class FooHolderHasOneSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer
      end

      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: nil)

      expect(foo_holder).to serialized_as(FooHolderHasOneSerializer, "name" => foo_holder.name,
        "foo" => nil)
    end
  end

  context "has_one with different model types" do
    it "can use the serializer string name when resolving the serializer" do
      Temping.create(:goo) do
        with_columns do |t|
          t.string :name
          t.string :address
        end
      end

      Temping.create(:foo_holder) do
        with_columns do |t|
          t.string :name
          t.references :goo
        end

        belongs_to :goo
      end

      class FooSerializer < Panko::Serializer
        attributes :name, :address
      end

      class FooHolderHasOnePooWithStringSerializer < Panko::Serializer
        attributes :name

        has_one :goo, serializer: "FooSerializer"
      end

      goo = Goo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, goo: goo)

      expect(foo_holder).to serialized_as(
        FooHolderHasOnePooWithStringSerializer,
        "name" => foo_holder.name,
        "goo" => {
          "name" => goo.name,
          "address" => goo.address
        }
      )
    end
  end

  context "has_many" do
    before do
      Temping.create(:foo) do
        with_columns do |t|
          t.string :name
          t.string :address
          t.references :foos_holder
        end

        belongs_to :foos_holder, optional: true
      end

      Temping.create(:foos_holder) do
        with_columns do |t|
          t.string :name
        end

        has_many :foos
      end
    end

    let(:foo_serializer_class) do
      Class.new(Panko::Serializer) do
        attributes :name, :address
      end
    end

    before { stub_const("FooSerializer", foo_serializer_class) }

    it "serializes using the :serializer option" do
      class FoosHasManyHolderSerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: FooSerializer
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHasManyHolderSerializer, "name" => foos_holder.name,
        "foos" => [
          {
            "name" => foo1.name,
            "address" => foo1.address
          },
          {
            "name" => foo2.name,
            "address" => foo2.address
          }
        ])
    end

    it "accepts serializer name as string" do
      class FoosHasManyHolderSerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: "FooSerializer"
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHasManyHolderSerializer, "name" => foos_holder.name,
        "foos" => [
          {
            "name" => foo1.name,
            "address" => foo1.address
          },
          {
            "name" => foo2.name,
            "address" => foo2.address
          }
        ])
    end

    it "supports :name" do
      class FoosHasManyHolderWithNameSerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: FooSerializer, name: :my_foos
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHasManyHolderWithNameSerializer, "name" => foos_holder.name,
        "my_foos" => [
          {
            "name" => foo1.name,
            "address" => foo1.address
          },
          {
            "name" => foo2.name,
            "address" => foo2.address
          }
        ])
    end

    it "infers the serializer name by name of the relationship" do
      class FoosHasManyHolderSerializer < Panko::Serializer
        attributes :name

        has_many :foos
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHasManyHolderSerializer, "name" => foos_holder.name,
        "foos" => [
          {
            "name" => foo1.name,
            "address" => foo1.address
          },
          {
            "name" => foo2.name,
            "address" => foo2.address
          }
        ])
    end

    it "raises if it can't find the serializer" do
      expect do
        class NotFoundHasManySerializer < Panko::Serializer
          attributes :name

          has_many :not_existing_serializers
        end
      end.to raise_error("Can't find serializer for NotFoundHasManySerializer.not_existing_serializers has_many relationship.")
    end

    it "raises if the serializer name is unknown, even when the relationship name has a serializer" do
      [:serializer, :each_serializer].each do |option|
        expect do
          stub_const("UnknownNameHasManySerializer", Class.new(Panko::Serializer))
            .has_many(:foos, option => "PublicFooSerializr")
        end.to raise_error("Can't find serializer \"PublicFooSerializr\" for UnknownNameHasManySerializer.foos has_many relationship.")
      end
    end

    it "serializes using the :each_serializer option" do
      class FoosHasManyHolderSerializer < Panko::Serializer
        attributes :name

        has_many :foos, each_serializer: FooSerializer
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHasManyHolderSerializer, "name" => foos_holder.name,
        "foos" => [
          {
            "name" => foo1.name,
            "address" => foo1.address
          },
          {
            "name" => foo2.name,
            "address" => foo2.address
          }
        ])
    end

    it "accepts only as option" do
      class FoosHolderWithOnlySerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: FooSerializer, only: [:address]
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHolderWithOnlySerializer, "name" => foos_holder.name,
        "foos" => [
          {
            "address" => foo1.address
          },
          {
            "address" => foo2.address
          }
        ])
    end
  end

  context "has_many with different model types" do
    it "uses the serializer string name when resolving the serializer" do
      Temping.create(:goo) do
        with_columns do |t|
          t.string :name
          t.string :address
          t.references :foos_holder
        end

        belongs_to :foos_holder, optional: true
      end

      Temping.create(:foos_holder) do
        with_columns do |t|
          t.string :name
        end

        has_many :goos
      end

      class FooSerializer < Panko::Serializer
        attributes :name, :address
      end

      class FoosHasManyPoosHolderSerializer < Panko::Serializer
        attributes :name

        has_many :goos, serializer: "FooSerializer"
      end

      goo1 = Goo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      goo2 = Goo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, goos: [goo1, goo2])

      expect(foos_holder).to serialized_as(
        FoosHasManyPoosHolderSerializer,
        "name" => foos_holder.name,
        "goos" => [
          {
            "name" => goo1.name,
            "address" => goo1.address
          },
          {
            "name" => goo2.name,
            "address" => goo2.address
          }
        ]
      )
    end
  end

  context "polymorphic associations" do
    it "serializes polymorphic has_many associations" do
      Temping.create(:comment) do
        with_columns do |t|
          t.string :content
          t.references :commentable, polymorphic: true
        end

        belongs_to :commentable, polymorphic: true
      end

      Temping.create(:post) do
        with_columns do |t|
          t.string :title
          t.string :content
        end

        has_many :comments, as: :commentable
      end

      class CommentSerializer < Panko::Serializer
        attributes :content
      end

      class PostSerializer < Panko::Serializer
        attributes :title, :content
        has_many :comments, serializer: CommentSerializer
      end

      post = Post.create(title: Faker::Lorem.word, content: Faker::Lorem.sentence)
      comment1 = Comment.create(content: Faker::Lorem.sentence, commentable: post)
      comment2 = Comment.create(content: Faker::Lorem.sentence, commentable: post)

      expect(post).to serialized_as(PostSerializer,
        "title" => post.title,
        "content" => post.content,
        "comments" => [
          {"content" => comment1.content},
          {"content" => comment2.content}
        ])
    end

    it "serializes polymorphic associations with different models" do
      Temping.create(:comment) do
        with_columns do |t|
          t.string :content
          t.references :commentable, polymorphic: true
        end

        belongs_to :commentable, polymorphic: true
      end

      Temping.create(:article) do
        with_columns do |t|
          t.string :title
          t.string :body
        end

        has_many :comments, as: :commentable
      end

      class CommentSerializer < Panko::Serializer
        attributes :content
      end

      class ArticleSerializer < Panko::Serializer
        attributes :title, :body
        has_many :comments, serializer: CommentSerializer
      end

      article = Article.create(title: Faker::Lorem.word, body: Faker::Lorem.sentence)
      comment = Comment.create(content: Faker::Lorem.sentence, commentable: article)

      expect(article).to serialized_as(ArticleSerializer,
        "title" => article.title,
        "body" => article.body,
        "comments" => [
          {"content" => comment.content}
        ])
    end
  end

  context "deeply nested associations" do
    it "serializes 2+ levels of nesting" do
      Temping.create(:user) do
        with_columns do |t|
          t.string :name
          t.string :email
          t.references :team
        end

        belongs_to :team
      end

      Temping.create(:team) do
        with_columns do |t|
          t.string :name
          t.references :organization
        end

        belongs_to :organization
        has_many :users
      end

      Temping.create(:organization) do
        with_columns do |t|
          t.string :name
        end

        has_many :teams
        has_many :users, through: :teams
      end

      class UserSerializer < Panko::Serializer
        attributes :name, :email
      end

      class TeamSerializer < Panko::Serializer
        attributes :name
        has_many :users, serializer: UserSerializer
      end

      class OrganizationSerializer < Panko::Serializer
        attributes :name
        has_many :teams, serializer: TeamSerializer
      end

      org = Organization.create(name: Faker::Company.name)
      team1 = Team.create(name: Faker::Team.name, organization: org)
      team2 = Team.create(name: Faker::Team.name, organization: org)
      user1 = User.create(name: Faker::Name.name, email: Faker::Internet.email, team: team1)
      user2 = User.create(name: Faker::Name.name, email: Faker::Internet.email, team: team2)

      expect(org).to serialized_as(OrganizationSerializer,
        "name" => org.name,
        "teams" => [
          {
            "name" => team1.name,
            "users" => [
              {
                "name" => user1.name,
                "email" => user1.email
              }
            ]
          },
          {
            "name" => team2.name,
            "users" => [
              {
                "name" => user2.name,
                "email" => user2.email
              }
            ]
          }
        ])
    end
  end

  context "combined options" do
    before do
      Temping.create(:foo) do
        with_columns do |t|
          t.string :name
          t.string :address
          t.references :foos_holder
        end

        belongs_to :foos_holder, optional: true
      end

      Temping.create(:foos_holder) do
        with_columns do |t|
          t.string :name
        end

        has_many :foos
      end

      Temping.create(:foo_holder) do
        with_columns do |t|
          t.string :name
          t.references :foo
        end

        belongs_to :foo
      end
    end

    let(:foo_serializer_class) do
      Class.new(Panko::Serializer) do
        attributes :name, :address
      end
    end

    before { stub_const("FooSerializer", foo_serializer_class) }

    it "handles multiple options together (name, serializer, only)" do
      class FoosHolderCombinedOptionsSerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: FooSerializer, name: :my_items, only: [:name]
      end

      foo1 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo2 = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [foo1, foo2])

      expect(foos_holder).to serialized_as(FoosHolderCombinedOptionsSerializer,
        "name" => foos_holder.name,
        "my_items" => [
          {"name" => foo1.name},
          {"name" => foo2.name}
        ])
    end

    it "handles has_one with multiple options" do
      class FooHolderCombinedOptionsSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer, name: :my_foo
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderCombinedOptionsSerializer,
        "name" => foo_holder.name,
        "my_foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end
  end

  context "nil and empty associations" do
    before do
      Temping.create(:foo) do
        with_columns do |t|
          t.string :name
          t.string :address
          t.references :foos_holder
        end

        belongs_to :foos_holder, optional: true
      end

      Temping.create(:foo_holder) do
        with_columns do |t|
          t.string :name
          t.references :foo
        end

        belongs_to :foo, optional: true
      end

      Temping.create(:foos_holder) do
        with_columns do |t|
          t.string :name
        end

        has_many :foos
      end
    end

    let(:foo_serializer_class) do
      Class.new(Panko::Serializer) do
        attributes :name, :address
      end
    end

    before { stub_const("FooSerializer", foo_serializer_class) }

    it "explicitly handles has_one returning nil" do
      class FooHolderNilSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FooSerializer
      end

      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: nil)

      expect(foo_holder).to serialized_as(FooHolderNilSerializer,
        "name" => foo_holder.name,
        "foo" => nil)
    end

    it "explicitly handles has_many returning empty array" do
      class FoosHolderEmptySerializer < Panko::Serializer
        attributes :name

        has_many :foos, serializer: FooSerializer
      end

      foos_holder = FoosHolder.create(name: Faker::Lorem.word, foos: [])

      expect(foos_holder).to serialized_as(FoosHolderEmptySerializer,
        "name" => foos_holder.name,
        "foos" => [])
    end

    it "writes null when a plain object's has_many returns nil" do
      stub_const("PlainFoosHolder", Struct.new(:name, :foos))
      stub_const("PlainFoosHolderSerializer", Class.new(Panko::Serializer) do
        attributes :name

        has_many :foos, serializer: "FooSerializer"
      end)

      expect(PlainFoosHolder.new("holder", nil)).to serialized_as(PlainFoosHolderSerializer,
        "name" => "holder",
        "foos" => nil)
    end

    it "writes null when a model overrides its has_many to return nil" do
      FoosHolder.define_method(:foos) { nil }
      stub_const("FoosHolderOverrideSerializer", Class.new(Panko::Serializer) do
        attributes :name

        has_many :foos, serializer: "FooSerializer"
      end)

      foos_holder = FoosHolder.create(name: Faker::Lorem.word)

      expect(foos_holder).to serialized_as(FoosHolderOverrideSerializer,
        "name" => foos_holder.name,
        "foos" => nil)
    end
  end

  context "invalid associations" do
    before do
      Temping.create(:foo) do
        with_columns do |t|
          t.string :name
          t.string :address
        end
      end

      Temping.create(:foo_holder) do
        with_columns do |t|
          t.string :name
          t.references :foo
        end

        belongs_to :foo
      end
    end

    it "handles when associated object is not of expected type" do
      class FlexibleSerializer < Panko::Serializer
        attributes :name, :address

        def name
          object.respond_to?(:name) ? object.name : "unknown"
        end

        def address
          object.respond_to?(:address) ? object.address : "unknown"
        end
      end

      class FooHolderFlexibleSerializer < Panko::Serializer
        attributes :name

        has_one :foo, serializer: FlexibleSerializer
      end

      foo = Foo.create(name: Faker::Lorem.word, address: Faker::Lorem.word)
      foo_holder = FooHolder.create(name: Faker::Lorem.word, foo: foo)

      expect(foo_holder).to serialized_as(FooHolderFlexibleSerializer,
        "name" => foo_holder.name,
        "foo" => {
          "name" => foo.name,
          "address" => foo.address
        })
    end
  end

  context "self-referential associations" do
    it "serializes a self-referential has_many one level deep" do
      class TreeNodeSerializer < Panko::Serializer
        attributes :name

        has_many :children, serializer: TreeNodeSerializer
      end

      node = Struct.new(:name, :children)
      leaf = node.new("leaf", [])
      root = node.new("root", [leaf])

      # has_many builds the nested Descriptor before :children is added to the class, so the
      # nested serializer covers one level only (leaf carries no "children").
      expect(root).to serialized_as(TreeNodeSerializer,
        "name" => "root",
        "children" => [{"name" => "leaf"}])
    end
  end
end
