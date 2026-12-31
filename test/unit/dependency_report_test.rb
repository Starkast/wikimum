# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../lib/services/dependency_report"

class DependencyReportTest < Minitest::Test
  NOW = Time.utc(2026, 12, 31, 12)
  RELEASED = {
    "commonmarker" => Time.utc(2026, 12, 1),
    "haml" => Time.utc(2026, 12, 31, 5),
    "json" => Time.utc(2026, 12, 24, 12)
  }.freeze
  OUTDATED = [
    "commonmarker (newest 3.1.0, installed 2.10.1, requested ~> 2.10)",
    "json (newest 3.3.2, installed 2.21.2)",
    "haml (newest 7.6.0, installed 7.5.2)"
  ].freeze
  FINDINGS = [34, 5].map do |line|
    { "filepath" => ".github/workflows/ci.yml", "line" => line,
      "message" => "ruby/setup-ruby can be updated from v1.350.0 to v1.353.0 (34b365e1e32b)" }
  end.freeze

  def report(outdated: OUTDATED, findings: FINDINGS)
    DependencyReport.new(outdated:, findings:, direct: %w[commonmarker haml], now: NOW,
                         released_at: ->(name, _version) { RELEASED.fetch(name) })
  end

  def test_body
    assert_equal <<~BODY.chomp, report.body
      <!-- dependency-report: ["commonmarker 3.1.0","haml 7.6.0","json 3.3.2","ruby/setup-ruby v1.353.0"] -->

      ## Ruby gems

      | Gem | Update | Released | 7-day cool-off |
      |---|---|---|---|
      | [`commonmarker`](https://rubygems.org/gems/commonmarker/versions/3.1.0) | 2.10.1 → 3.1.0 (major, `Gemfile` requires `~> 2.10`) | 2026-12-01 | OK |
      | [`haml`](https://rubygems.org/gems/haml/versions/7.6.0) | 7.5.2 → 7.6.0 | 2026-12-31 | until 2027-01-07 |
      | [`json`](https://rubygems.org/gems/json/versions/3.3.2) (transitive) | 2.21.2 → 3.3.2 (major) | 2026-12-24 | OK |

      ## GitHub Actions

      <pre>.github/workflows/ci.yml:5  ruby/setup-ruby can be updated from v1.350.0 to v1.353.0 (34b365e1e32b)
      .github/workflows/ci.yml:34  ruby/setup-ruby can be updated from v1.350.0 to v1.353.0 (34b365e1e32b)</pre>
    BODY
  end

  def test_comments_only_on_what_is_new
    assert_nil report.comment(report.body)

    previous = report(outdated: OUTDATED.first(2), findings: [])
    assert_equal <<~COMMENT.chomp, report.comment(previous.body)
      ## New gem versions

      | Gem | Update | Released | 7-day cool-off |
      |---|---|---|---|
      | [`haml`](https://rubygems.org/gems/haml/versions/7.6.0) | 7.5.2 → 7.6.0 | 2026-12-31 | until 2027-01-07 |

      ## New action versions

      <pre>ruby/setup-ruby v1.353.0</pre>
    COMMENT
  end

  def test_everything_is_new_after_a_clean_report
    clean = report(outdated: [], findings: [])

    assert_predicate clean, :clean?
    assert_nil clean.comment(report.body)
    assert_includes report.comment(clean.body), "json"
  end

  def test_refuses_output_it_does_not_understand
    assert_raises(ArgumentError) { report(outdated: ["Could not find gem"]) }
  end
end
