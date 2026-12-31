$LOAD_PATH.unshift File.expand_path("../../lib", __dir__)
require "minitest/autorun"
require "underpin/prover"

module ProverHelpers
  Trace, Isolated, Diagram, Compare, NotProvable = Underpin::Trace, Underpin::Isolated, Underpin::Diagram, Underpin::Compare, Underpin::NotProvable

  def schema(&) = Underpin::Schema.define(&)

  # Every applicant of a small schema, straight from the lists in the test and not from the library.
  def everybody(domains)
    first, *rest = domains.values
    first.product(*rest).map { |values| domains.keys.zip(values).to_h }
  end

  # The traced method on a plain Struct, without any class of the library in between.
  def real(method, facts)
    @structs ||= {}
    method.call((@structs[facts.keys] ||= Struct.new(*facts.keys)).new(*facts.values))
  end

  def assert_traced_right(schema, domains, by: Trace, &method)
    diagram = Diagram.from(by.run(schema, &method))
    everybody(domains).each { |facts| assert_equal [real(method, facts)], [diagram.decide(facts)], facts.inspect }
    diagram
  end

  def assert_refused(schema, by: Trace, field: nil, operation: nil, **options, &method)
    refusal = assert_raises(NotProvable) { by.run(schema, **options, &method) }
    assert_equal field, refusal.field, refusal.message if field
    assert_equal operation, refusal.operation, refusal.message if operation
    refusal
  end

  def compare(schema, old, new)
    Compare.call(*[old, new].map { |method| Diagram.from(Trace.run(schema, &method)) })
  end
end

Minitest::Test.include(ProverHelpers)
