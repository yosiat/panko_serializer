# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe "parent_class dispatch - Symbol-body Method Attribute contract" do
  def attribute(name, source = name)
    Panko::CodeGen::Attribute.new(name: name, source: source)
  end

  def method_attribute(name, body)
    Panko::CodeGen::MethodAttribute.new(name: name, body: body)
  end

  def descriptor_with(name:, parent_class:, attributes: [], method_attributes: [], associations: [], model: nil)
    Panko::CodeGen::Descriptor.new(
      name: name,
      model: model,
      parent_class: parent_class,
      attributes: attributes,
      method_attributes: method_attributes,
      associations: associations
    )
  end

  def compile(descriptor, mode)
    Panko::CodeGen.compile(descriptor, output: mode).new(descriptor: descriptor)
  end

  describe "@object / @context / @scope populated for user code reading them" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        it "exposes the per-record ivars on self before the Symbol-body method dispatches" do
          stub_const("ParentClassDispatchSpec_Ivars", Class.new {
            def tag
              "object=#{@object["name"]}|context=#{@context}|scope=#{@scope}"
            end
          })

          descriptor = descriptor_with(
            name: "ParentClassDispatchSpec_IvarsSerializer_#{mode}",
            parent_class: ParentClassDispatchSpec_Ivars,
            attributes: [attribute(:name)],
            method_attributes: [method_attribute(:tag, :tag)]
          )
          generated = compile(descriptor, mode)
          result = generated.serialize_one({"name" => "alice"}, context: "env1", scope: "v1")
          parsed = (mode == :json) ? Oj.load(result) : result
          expect(parsed).to eq("name" => "alice", "tag" => "object=alice|context=env1|scope=v1")
        end
      end
    end
  end

  describe "Callable-body and Symbol-body coexist in the same Descriptor" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        it "calls the Symbol via direct dispatch and the Callable via @cb_<name>.call(...) in one Generated Class" do
          stub_const("ParentClassDispatchSpec_Mixed", Class.new {
            def shouty_name
              @object["name"].upcase
            end
          })

          descriptor = descriptor_with(
            name: "ParentClassDispatchSpec_MixedSerializer_#{mode}",
            parent_class: ParentClassDispatchSpec_Mixed,
            attributes: [attribute(:id)],
            method_attributes: [
              method_attribute(:shouty_name, :shouty_name),
              method_attribute(:static, -> { 42 }),
              method_attribute(:context_tag, ->(_record, context) { "ctx=#{context}" })
            ]
          )
          generated = compile(descriptor, mode)
          result = generated.serialize_one({"id" => 1, "name" => "alice"}, context: "env")
          parsed = (mode == :json) ? Oj.load(result) : result
          expect(parsed).to eq(
            "id" => 1,
            "shouty_name" => "ALICE",
            "static" => 42,
            "context_tag" => "ctx=env"
          )
        end
      end
    end
  end

  describe "private method on parent_class callable as Symbol-body - private-dispatch compat" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        it "invokes the private method via no-explicit-receiver dispatch on self" do
          stub_const("ParentClassDispatchSpec_Private", Class.new {
            private def secret_tag
              "secret:#{@object["name"]}"
            end
          })

          descriptor = descriptor_with(
            name: "ParentClassDispatchSpec_PrivateSerializer_#{mode}",
            parent_class: ParentClassDispatchSpec_Private,
            attributes: [attribute(:id)],
            method_attributes: [method_attribute(:secret_tag, :secret_tag)]
          )
          generated = compile(descriptor, mode)
          result = generated.serialize_one({"id" => 1, "name" => "alice"})
          parsed = (mode == :json) ? Oj.load(result) : result
          expect(parsed).to eq("id" => 1, "secret_tag" => "secret:alice")
        end
      end
    end
  end

  describe "Self-recursion: each nested Generated Class frame sees its own @object / @context / @scope" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        # One instance serves every depth (@replies_serializer = self), and each _write_one / _to_hash
        # entry writes @object / @context / @scope. Only leaves are checked: no nested call runs before their tag.
        it "each leaf frame's Symbol-body method reads its own @object / @context / @scope" do
          stub_const("ParentClassDispatchSpec_RecursiveBase", Class.new {
            def tag
              "id=#{@object["id"]}|ctx=#{@context}|scope=#{@scope}"
            end
          })

          comment = Panko::CodeGen::Descriptor.new(
            name: "ParentClassDispatchSpec_RecursiveSerializer_#{mode}",
            model: nil,
            parent_class: ParentClassDispatchSpec_RecursiveBase,
            attributes: [attribute(:id)],
            method_attributes: [method_attribute(:tag, :tag)],
            associations: []
          )
          comment.associations << Panko::CodeGen::Association.new(
            name: :replies, kind: :has_many, descriptor: comment
          )
          generated = compile(comment, mode)
          record = {
            "id" => 1,
            "replies" => [
              {"id" => 2, "replies" => []},
              {"id" => 3, "replies" => []}
            ]
          }
          result = generated.serialize_one(record, context: "env1", scope: "alice")
          parsed = (mode == :json) ? Oj.load(result) : result
          expect(parsed["replies"][0]).to eq(
            "id" => 2, "replies" => [], "tag" => "id=2|ctx=env1|scope=alice"
          )
          expect(parsed["replies"][1]).to eq(
            "id" => 3, "replies" => [], "tag" => "id=3|ctx=env1|scope=alice"
          )
        end
      end
    end
  end

  describe "Symbol resolving to a non-existent method raises Ruby's NameError at serialize time" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        it "raises NameError at serialize_one time, not at Compile time" do
          stub_const("ParentClassDispatchSpec_MissingMethodBase", Class.new {
          })

          descriptor = descriptor_with(
            name: "ParentClassDispatchSpec_MissingMethodSerializer_#{mode}",
            parent_class: ParentClassDispatchSpec_MissingMethodBase,
            attributes: [attribute(:id)],
            method_attributes: [method_attribute(:greeting, :nonexistent)]
          )

          generated = nil
          expect { generated = compile(descriptor, mode) }.not_to raise_error
          expect { generated.serialize_one({"id" => 1}) }.to raise_error(NameError, /nonexistent/)
        end
      end
    end
  end
end
