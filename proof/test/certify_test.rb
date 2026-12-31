# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../certify"

class CertifyTest < Minitest::Test
  REPORT = File.join(Proof::ROOT, "reports/certificate.json")

  def test_the_schema_is_the_declared_domain
    fields = Proof::SCHEMA.fields

    assert_equal Appetite::Fields::DOMAIN.keys, fields.map(&:name)
    assert_equal Appetite::Fields::OPTIONAL.keys, fields.select { |field| field.value(field.high).nil? }.map(&:name)
  end

  def test_only_possible_applicants
    facts = Proof::SCHEMA.lowest

    assert Proof::SCHEMA.valid?(facts)
    refute Proof::SCHEMA.valid?({ **facts, years_owned: 9, years_in_business: 3 })
    refute Proof::SCHEMA.valid?({ **facts, quoted_on: facts[:effective_on] + 1 })
    assert Proof::SCHEMA.valid?({ **facts, years_owned: 9, years_in_business: nil })
  end

  # Somebody changed a proved file and did not prove it again.
  def test_the_committed_certificate_names_the_files_as_they_are
    claims = JSON.parse(File.read(REPORT), symbolize_names: true)

    assert claims[:equal]
    assert_equal Proof.hashes, claims.slice(*Proof::FILES.keys)
    assert_equal Digest::SHA256.file(Proof::RULEBOOKS.first).hexdigest, claims[:rulebook]
  end

  # One dollar in one rule. The proof has to find it and to name the one applicant who stands there.
  def test_one_dollar_is_found
    Dir.mktmpdir do |folder|
      wrong = File.join(folder, "wrong.json")
      File.write(wrong, one_dollar_less)
      old, new = [-> { Proof.legacy }, -> { Proof.service(wrong) }].map { |job| Thread.new(&job) }.map { |thread| Underpin::Diagram.from(thread.value) }
      certificate = Proof.certificate(old, new, wrong)

      refute certificate[:equal]
      assert_equal 750_000, certificate[:witness][:facts][:payroll]
      assert_equal %i[accept refer], certificate[:witness].values_at(:before, :after).map { |answer| answer[:outcome] }
      assert_equal [%w[accept refer]], certificate[:summary].map { |kind| kind.values_at(:from, :to) }.uniq
    end
  end

  private

  def one_dollar_less
    bytes = File.read(Proof::RULEBOOKS.first)
    assert_includes bytes, "750000"
    bytes.gsub("750000", "749999")
  end
end
