Gem::Specification.new do |spec|
  spec.name = "zeus-lang"
  spec.version = "0.1.0"
  spec.summary = "Call native libraries compiled by Zeus from Ruby"
  spec.authors = ["Olivier Bonnaure"]
  spec.homepage = "https://github.com/solisoft/zeus"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"
  spec.files = ["lib/zeus.rb"]
  spec.add_dependency "fiddle", ">= 1.1", "< 2"
  spec.add_dependency "json", ">= 2", "< 3"
end
