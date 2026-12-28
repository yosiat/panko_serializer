# frozen_string_literal: true

module Fixtures
  # Enough attributes for the filtered Hash literal, which must read the columns like the unfiltered one.
  module FilteredLiteralSpecialized
    CONFIG = Panko::CodeGen::Config.new
    DESCRIPTOR = Panko::CodeGen::Descriptor.new(
      name: "FilteredLiteralSpecializedSerializer",
      model: Event,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :name, source: :name),
        Panko::CodeGen::Attribute.new(name: :seats, source: :seats),
        Panko::CodeGen::Attribute.new(name: :online, source: :online),
        Panko::CodeGen::Attribute.new(name: :starts_at, source: :starts_at)
      ],
      method_attributes: [],
      associations: []
    )
    MODES = %i[hash]

    def self.sanity_record
      Event.new(id: 1, name: "launch", seats: 7, online: true, starts_at: Time.utc(2025, 1, 2, 3, 4, 5))
    end

    def self.expected_output(_mode)
      {
        "id" => 1,
        "name" => "launch",
        "seats" => 7,
        "online" => true,
        "starts_at" => "2025-01-02T03:04:05.000Z"
      }
    end
  end
end
