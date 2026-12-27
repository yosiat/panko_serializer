# frozen_string_literal: true

require "spec_helper"

describe Panko::SerializerResolver do
  it "resolves serializer on singular name" do
    class CoolSerializer < Panko::Serializer
    end

    result = Panko::SerializerResolver.resolve("cool", Object)

    expect(result).to eq(CoolSerializer)
  end

  it "resolves serializer on plural name" do
    class PersonSerializer < Panko::Serializer
    end

    result = Panko::SerializerResolver.resolve("persons", Object)

    expect(result).to eq(PersonSerializer)
  end

  it "resolves serializer on multiple-word name" do
    class MyCoolSerializer < Panko::Serializer
    end

    result = Panko::SerializerResolver.resolve("my_cool", Object)

    expect(result).to eq(MyCoolSerializer)
  end

  it "resolves serializer in namespace first" do
    class CoolSerializer < Panko::Serializer
    end

    module MyApp
      class CoolSerializer < Panko::Serializer
      end

      class PersonSerializer < Panko::Serializer
      end
    end

    result = Panko::SerializerResolver.resolve("cool", MyApp::PersonSerializer)
    expect(result).to eq(MyApp::CoolSerializer)

    result = Panko::SerializerResolver.resolve("cool", Panko)
    expect(result).to eq(CoolSerializer)
  end

  it "resolves a given full serializer name, top level before the namespace" do
    class FullNameSerializer < Panko::Serializer
    end

    module FullNameApp
      class FullNameSerializer < Panko::Serializer
      end

      class OnlyHereSerializer < Panko::Serializer
      end
    end

    from = FullNameApp::OnlyHereSerializer
    expect(Panko::SerializerResolver.resolve_given_name("OnlyHereSerializer", from)).to eq(FullNameApp::OnlyHereSerializer)
    expect(Panko::SerializerResolver.resolve_given_name("FullNameSerializer", from)).to eq(FullNameSerializer)
    expect(Panko::SerializerResolver.resolve_given_name("FullNameApp::FullNameSerializer", from)).to eq(FullNameApp::FullNameSerializer)
  end

  describe "errors cases" do
    it "returns nil when the serializer name can't be found" do
      expect(Panko::SerializerResolver.resolve("nonexistent_model", Object)).to be_nil
    end

    it "returns nil when the serializer is not Panko::Serializer" do
      class SomeObjectSerializer
      end

      expect(Panko::SerializerResolver.resolve("some_object", Object)).to be_nil
    end
  end
end
