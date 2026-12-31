# frozen_string_literal: true

require_relative "support"

# The monolith and the service each declare the facts they accept. A proof is about one domain, so the two have to be
# the same one. They share no code on purpose: the service has to stand alone.
class DomainTest < Minitest::Test
  FIELDS = Appetite::Fields
  INPUTS = Appetite::Inputs

  def test_the_fields_are_the_same_and_in_the_same_order
    assert_equal FIELDS::DOMAIN.keys, INPUTS.members
    assert_equal FIELDS::REQUIRED.keys, INPUTS::REQUIRED
  end

  def test_each_field_has_the_same_values
    FIELDS::DOMAIN.each do |field, allowed|
      declared =
        if field == :class_code then AppetiteSupport.rulebook(1).classes.keys.sort
        elsif INPUTS::NAMES.key?(field) then INPUTS::NAMES[field].map(&:to_sym)
        elsif INPUTS::BOOLEANS.include?(field) then [true, false]
        else INPUTS::NUMBERS.fetch(field)
        end

      assert_equal field == :class_code ? allowed.sort : allowed, declared, field.to_s
    end
  end

  def test_every_rulebook_knows_every_class_code
    (1..13).each { |version| assert_equal FIELDS::CLASS_CODES.sort, AppetiteSupport.rulebook(version).classes.keys.sort }
  end
end
