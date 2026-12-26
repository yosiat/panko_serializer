# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "sti_specialized"

RSpec.describe "Generated Class for Fixtures::StiSpecialized" do
  let(:descriptor) { Fixtures::StiSpecialized::DESCRIPTOR }
  let(:config) { Fixtures::StiSpecialized::CONFIG }

  describe "#serialize_one - STI intersection through the Specialized path" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(descriptor, output: mode, config: config) }
        let(:generated) { generated_class.new(descriptor: descriptor) }

        it "serializes both a Vehicle and a Car through the same Generated Class" do
          vehicle = Vehicle.create!(vin: "ABC123", make: "FORD")
          car = Car.create!(vin: "XYZ789", make: "FORD")
          vehicle_out = generated.serialize_one(vehicle)
          car_out = generated.serialize_one(car)
          expected_vehicle = case mode
          when :json then '{"vin":"ABC123","make":"FORD"}'
          when :hash then {"vin" => "ABC123", "make" => "FORD"}
          end
          expected_car = case mode
          when :json then '{"vin":"XYZ789","make":"Ford"}'
          when :hash then {"vin" => "XYZ789", "make" => "Ford"}
          end
          expect(vehicle_out).to eq(expected_vehicle)
          expect(car_out).to eq(expected_car)
        end

        it "emits both Vehicle and Car in a single serialize_many call" do
          vehicle = Vehicle.create!(vin: "ABC123", make: "FORD")
          car = Car.create!(vin: "XYZ789", make: "FORD")
          output = generated.serialize_many([vehicle, car])
          case mode
          when :json
            expect(output).to eq('[{"vin":"ABC123","make":"FORD"},{"vin":"XYZ789","make":"Ford"}]')
          when :hash
            expect(output).to eq([
              {"vin" => "ABC123", "make" => "FORD"},
              {"vin" => "XYZ789", "make" => "Ford"}
            ])
          end
        end
      end
    end
  end
end
