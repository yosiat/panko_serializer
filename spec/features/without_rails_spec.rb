# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

# spec_helper loads ActiveRecord, which hides an ActiveSupport require missing
# from lib/. These run in a new process that loads only Panko.
describe "Panko without Rails" do
  def run_ruby(script)
    lib = File.expand_path("../../lib", __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, "-I", lib, "-e", "require 'panko_serializer'\n#{script}")
    expect(status).to be_success, err
    out.lines(chomp: true)
  end

  it "finds association serializers by name" do
    out = run_ruby(<<~RUBY)
      abort "ActiveRecord is loaded" if defined?(ActiveRecord)

      class AuthorSerializer < Panko::Serializer
        attributes :name
      end

      module Api
        class CommentSerializer < Panko::Serializer
          attributes :body
        end

        class PostSerializer < Panko::Serializer
          attributes :title
          has_one :author
          has_one :editor, serializer: "AuthorSerializer"
          has_many :comments
        end
      end

      post = {
        "title" => "Hi",
        "author" => {"name" => "Ann"},
        "editor" => {"name" => "Bob"},
        "comments" => [{"body" => "Yes"}]
      }
      puts Api::PostSerializer.new.serialize_to_json(post)
      puts Panko::ArraySerializer.new([post], each_serializer: Api::PostSerializer).to_json
    RUBY

    json = '{"title":"Hi","author":{"name":"Ann"},"editor":{"name":"Bob"},"comments":[{"body":"Yes"}]}'
    expect(out).to eq([json, "[#{json}]"])
  end

  it "builds a response and transforms keys" do
    out = run_ruby(<<~RUBY)
      Panko.configure { |config| config.key_transform = :camel_lower }

      class PersonSerializer < Panko::Serializer
        attributes :first_name
      end

      person = Struct.new(:first_name).new("Ann")
      puts Panko::Response.create { |r| {ok: true, person: r.serializer(person, PersonSerializer)} }.to_json
    RUBY

    expect(out).to eq(['{"ok":true,"person":{"firstName":"Ann"}}'])
  end
end
