# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen/runtime"

describe Panko::CodeGen::Runtime do
  describe ".runtime_filters" do
    let(:plain_serializer) { Class.new(Panko::Serializer) }

    it "returns nil when only and except are nil or empty" do
      expect(described_class.runtime_filters(plain_serializer, nil, nil, nil, nil)).to be_nil
      expect(described_class.runtime_filters(plain_serializer, nil, nil, [], {})).to be_nil
    end

    it "adapts non-empty only/except without filters_for" do
      expect(described_class.runtime_filters(plain_serializer, nil, nil, [:id], nil)).to eq(only: [:id])
      expect(described_class.runtime_filters(plain_serializer, nil, nil, nil, [:secret])).to eq(except: [:secret])
    end

    it "falls back to caller filters when filters_for returns nil" do
      serializer = Class.new(Panko::Serializer) do
        def self.filters_for(_context, _scope)
          nil
        end
      end

      expect(described_class.runtime_filters(serializer, nil, nil, nil, nil)).to be_nil
      expect(described_class.runtime_filters(serializer, nil, nil, [:id], nil)).to eq(only: [:id])
    end

    it "applies filters_for overrides over caller filters" do
      serializer = Class.new(Panko::Serializer) do
        def self.filters_for(context, scope)
          {only: context[:only], except: scope}
        end
      end

      expect(described_class.runtime_filters(serializer, {only: [:id, :name]}, [:name], [:title], nil))
        .to eq(only: [:id])
    end

    it "still passes invalid non-empty filter types through to FilterAdapter validation" do
      expect {
        described_class.runtime_filters(plain_serializer, nil, nil, "invalid", nil)
      }.to raise_error(ArgumentError, /Array or Hash/)
    end
  end
end
