# frozen_string_literal: true

require "panko/code_gen"
require "tmpdir"

RSpec.describe "Compile-time errors" do
  describe "Error hierarchy" do
    it "Error subclasses StandardError" do
      expect(Panko::CodeGen::Error.superclass).to eq(StandardError)
    end

    it "DescriptorError and CompileError are direct children of Error" do
      expect(Panko::CodeGen::DescriptorError.superclass).to eq(Panko::CodeGen::Error)
      expect(Panko::CodeGen::CompileError.superclass).to eq(Panko::CodeGen::Error)
    end

    it "NameCollisionError, UnknownSourceError, ArityError subclass CompileError" do
      expect(Panko::CodeGen::NameCollisionError.superclass).to eq(Panko::CodeGen::CompileError)
      expect(Panko::CodeGen::UnknownSourceError.superclass).to eq(Panko::CodeGen::CompileError)
      expect(Panko::CodeGen::ArityError.superclass).to eq(Panko::CodeGen::CompileError)
    end
  end

  describe "DescriptorError - structural, at Data.new" do
    describe "Descriptor" do
      it "raises when name is nil" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: nil, model: nil, attributes: [], method_attributes: [], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#name/)
      end

      it "raises when name is an empty String" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "", model: nil, attributes: [], method_attributes: [], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#name/)
      end

      it "raises when model is neither nil nor a Class" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: "NotAClass", attributes: [], method_attributes: [], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#model/)
      end

      it "raises when attributes contains a non-Attribute element" do
        ma = Panko::CodeGen::MethodAttribute.new(name: :x, body: -> {})
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [ma], method_attributes: [], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#attributes/)
      end

      it "raises when method_attributes contains a non-MethodAttribute element" do
        attr = Panko::CodeGen::Attribute.new(name: :x)
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [attr], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#method_attributes/)
      end

      it "raises when associations contains a non-Association element" do
        attr = Panko::CodeGen::Attribute.new(name: :x)
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [], associations: [attr], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#associations/)
      end

      it "raises when attributes is not an Array" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: nil, method_attributes: [], associations: [], parent_class: Fixtures::BaseSerializer
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#attributes/)
      end

      it "parent_class: is required - raises ArgumentError when the kwarg is omitted" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [], associations: []
          )
        }.to raise_error(ArgumentError, /parent_class/)
      end

      it "parent_class: raises when it is nil" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [], associations: [], parent_class: nil
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#parent_class/)
      end

      it "parent_class: raises when it is not a Class" do
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [], associations: [], parent_class: "Object"
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#parent_class/)
      end

      it "parent_class: raises when it is a Module that is not a Class" do
        mod = Module.new
        expect {
          Panko::CodeGen::Descriptor.new(
            name: "X", model: nil, attributes: [], method_attributes: [], associations: [], parent_class: mod
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Descriptor#parent_class/)
      end
    end

    describe "Attribute" do
      it "defaults source to name when omitted" do
        attr = Panko::CodeGen::Attribute.new(name: :title)
        expect(attr).to be_frozen
        expect(attr.source).to eq(:title)
      end

      it "raises when name is not a Symbol" do
        expect {
          Panko::CodeGen::Attribute.new(name: "title")
        }.to raise_error(Panko::CodeGen::DescriptorError)
      end

      it "raises when source is not a Symbol" do
        expect {
          Panko::CodeGen::Attribute.new(name: :title, source: "raw")
        }.to raise_error(Panko::CodeGen::DescriptorError)
      end
    end

    describe "MethodAttribute" do
      it "raises when name is not a Symbol" do
        expect {
          Panko::CodeGen::MethodAttribute.new(name: "x", body: -> {})
        }.to raise_error(Panko::CodeGen::DescriptorError)
      end

      it "raises when body does not respond to #call" do
        expect {
          Panko::CodeGen::MethodAttribute.new(name: :x, body: 42)
        }.to raise_error(Panko::CodeGen::DescriptorError)
      end

      it "raises when body is an UnboundMethod (must be bound before inclusion)" do
        unbound = String.instance_method(:length)
        expect {
          Panko::CodeGen::MethodAttribute.new(name: :x, body: unbound)
        }.to raise_error(Panko::CodeGen::DescriptorError)
      end
    end

    describe "Association" do
      let(:inner) {
        Panko::CodeGen::Descriptor.new(
          name: "InnerSerializer",
          model: nil,
          parent_class: Fixtures::BaseSerializer,
          attributes: [],
          method_attributes: [],
          associations: []
        )
      }

      it "defaults source to name when source kwarg is omitted" do
        assoc = Panko::CodeGen::Association.new(
          name: :author, kind: :has_one, descriptor: inner
        )
        expect(assoc.source).to eq(:author)
      end

      it "raises when name is not a Symbol" do
        expect {
          Panko::CodeGen::Association.new(
            name: "author", kind: :has_one, descriptor: inner
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#name/)
      end

      it "raises when source is not a Symbol" do
        expect {
          Panko::CodeGen::Association.new(
            name: :author, kind: :has_one, descriptor: inner, source: "writer"
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#source/)
      end

      it "raises when kind is not :has_one or :has_many" do
        expect {
          Panko::CodeGen::Association.new(
            name: :author, kind: :has_any, descriptor: inner
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#kind/)
      end

      it "raises when descriptor is not a Descriptor" do
        expect {
          Panko::CodeGen::Association.new(
            name: :author, kind: :has_one, descriptor: "not a descriptor"
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#descriptor/)
      end

      it "raises when if: is present but not a Callable" do
        expect {
          Panko::CodeGen::Association.new(
            name: :author, kind: :has_one, descriptor: inner, if: 42
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#if/)
      end

      it "raises when if: is an UnboundMethod (must be bound before inclusion)" do
        unbound = String.instance_method(:length)
        expect {
          Panko::CodeGen::Association.new(
            name: :author, kind: :has_one, descriptor: inner, if: unbound
          )
        }.to raise_error(Panko::CodeGen::DescriptorError, /Association#if/)
      end
    end
  end

  describe "generated source that does not parse" do
    let(:descriptor) do
      Panko::CodeGen::Descriptor.new(
        name: "PostDescriptor", model: nil, parent_class: Fixtures::BaseSerializer,
        attributes: [], method_attributes: [], associations: []
      )
    end

    before { allow(Panko::CodeGen::Generator).to receive(:emit).and_return("class (") }

    it "raises CompileError, not SyntaxError" do
      expect {
        Panko::CodeGen.compile(descriptor, output: :json)
      }.to raise_error(Panko::CodeGen::CompileError, /PostDescriptor: generated json source does not parse/)
    end
  end

  describe "Message convention" do
    it "DescriptorError names the Field, kind, rule, and observed value" do
      expect {
        Panko::CodeGen::Attribute.new(name: "title")
      }.to raise_error(Panko::CodeGen::DescriptorError) { |err|
        expect(err.message).to include("Attribute#name")
        expect(err.message).to include("Symbol")
        expect(err.message).to include('"title"')
      }
    end
  end

  describe "Dump-side parity - Dump shares Validator with Compiler" do
    # +Dump+ checks the path before the Descriptor, so the example passes a valid +path:+.
    it "ArityError parity - Dump raises the same class as Compile" do
      descriptor = Panko::CodeGen::Descriptor.new(
        name: "PostDescriptor",
        model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: [],
        method_attributes: [
          Panko::CodeGen::MethodAttribute.new(name: :likes_count, body: ->(_a, _b, _c, _d) { :ok })
        ],
        associations: []
      )
      Dir.mktmpdir do |dir|
        target = File.join(dir, "post_descriptor_json.rb")
        expect {
          Panko::CodeGen.dump(descriptor, output: :json, path: target)
        }.to raise_error(
          Panko::CodeGen::ArityError,
          "PostDescriptor#likes_count: MethodAttribute#body has arity 4; must be 0, 1, 2, or 3."
        )
        expect(Dir.children(dir)).to be_empty
      end
    end
  end
end
