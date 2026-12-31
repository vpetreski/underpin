require_relative "lib/underpin/version"

Gem::Specification.new do |spec|
  spec.name = "underpin-prover"
  spec.version = Underpin::VERSION
  spec.summary = "Shows that two Ruby methods decide alike for every applicant of a declared schema, or names one who gets two answers"
  spec.authors = ["Vanja Petreski"]
  spec.homepage = "https://github.com/vpetreski/underpin"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 4.0"
  spec.files = Dir["lib/**/*.rb", "README.md", base: __dir__]
end
