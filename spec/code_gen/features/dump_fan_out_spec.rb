# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "panko/code_gen"
require "nested_composition"

RSpec.describe "Panko::CodeGen.dump (multi-file fan-out)" do
  describe "Fixtures::NestedComposition - one file per Generated Class" do
    let(:descriptor) { Fixtures::NestedComposition::DESCRIPTOR }
    let(:config) { Fixtures::NestedComposition::CONFIG }

    it "writes 3 files to the same directory under deterministic basenames" do
      Dir.mktmpdir do |dir|
        target = File.join(dir, "nested_composition_post_serializer_json.rb")
        Panko::CodeGen.dump(descriptor, output: :json, config: config, path: target)

        expect(Dir.children(dir).sort).to eq(%w[
          nested_composition_author_serializer_json.rb
          nested_composition_comment_serializer_json.rb
          nested_composition_post_serializer_json.rb
        ])
      end
    end
  end

  describe "outer-file path: argument is honored verbatim" do
    let(:descriptor) { Fixtures::NestedComposition::DESCRIPTOR }
    let(:config) { Fixtures::NestedComposition::CONFIG }

    it "places sibling inner files in the same directory regardless of the outer file's basename" do
      Dir.mktmpdir do |dir|
        target = File.join(dir, "an_arbitrary_name.rb")
        Panko::CodeGen.dump(descriptor, output: :json, config: config, path: target)

        expect(Dir.children(dir).sort).to eq(%w[
          an_arbitrary_name.rb
          nested_composition_author_serializer_json.rb
          nested_composition_comment_serializer_json.rb
        ])
      end
    end
  end
end
