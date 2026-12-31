# frozen_string_literal: true

require "cgi"
require "json"

# The issue and comments that bin/dependency-report posts
class DependencyReport
  MARKER = "<!-- dependency-report: "
  COOL_OFF = 7 * 24 * 60 * 60
  OUTDATED = /\A(?<name>\S+) \(newest (?<newest>[^\s,]+), installed (?<installed>[^\s,]+)(?:, requested (?<requested>.+))?\)\z/
  ACTION_UPDATE = /\A(?<name>\S+) can be updated from \S+ to (?<newest>\S+)/

  Outdated = Data.define(:name, :newest, :installed, :requested) do
    def self.parse(line)
      match = OUTDATED.match(line) or raise ArgumentError, "Unexpected Bundler output: #{line}"
      new(**match.named_captures(symbolize_names: true))
    end

    def key = "#{name} #{newest}"

    def major? = Gem::Version.new(newest).segments.first != Gem::Version.new(installed).segments.first

    def allowed?
      requested.nil? || Gem::Requirement.new(requested.split(", ")).satisfied_by?(Gem::Version.new(newest))
    end
  end

  # Takes the lines from `bundle outdated --parseable`, the findings from
  # `arbitre update --format json`, the names in the Gemfile, and something that
  # tells when a version of a gem was released
  def initialize(outdated:, findings:, direct:, released_at:, now: Time.now)
    @gems = outdated.map { |line| Outdated.parse(line) }
                    .sort_by { |gem| [direct.include?(gem.name) ? 0 : 1, gem.name] }
    @findings = findings.sort_by { |finding| finding.values_at("filepath", "line") }
    @direct = direct
    @released_at = Hash.new { |cache, gem| cache[gem] = released_at.call(gem.name, gem.newest) }
    @now = now
  end

  def clean? = @gems.empty? && @findings.empty?

  def body
    return "#{state}\nBoth checks passed with no outstanding updates." if clean?

    lines = @findings.map { |finding| "#{finding["filepath"]}:#{finding["line"]}  #{finding["message"]}" }
    [state, "## Ruby gems", gem_table(@gems), "## GitHub Actions", list(lines)].join("\n\n")
  end

  # What's new since the report in previous_body, nil when there's nothing
  def comment(previous_body)
    reported = JSON.parse(previous_body.lines.first.delete_prefix(MARKER).delete_suffix(" -->\n"))
    gems = @gems.reject { |gem| reported.include?(gem.key) }
    actions = action_keys - reported

    sections = []
    sections.push("## New gem versions", gem_table(gems)) if gems.any?
    sections.push("## New action versions", list(actions)) if actions.any?
    sections.join("\n\n") if sections.any?
  end

  private

  # GitHub doesn't notify about edits, so new versions are commented on. The
  # next run reads this to tell which ones are new.
  def state = "#{MARKER}#{JSON.generate(@gems.map(&:key) + action_keys)} -->"

  def action_keys
    @findings.filter_map { |finding| ACTION_UPDATE.match(finding["message"]) }
             .map { |match| "#{match[:name]} #{match[:newest]}" }.uniq
  end

  def list(lines)
    lines.empty? ? "Up to date." : "<pre>#{CGI.escapeHTML(lines.join("\n"))}</pre>"
  end

  def gem_table(gems)
    return "Up to date." if gems.empty?

    ["| Gem | Update | Released | 7-day cool-off |", "|---|---|---|---|", *gems.map { |gem| row(gem) }].join("\n")
  end

  def row(gem)
    name = "[`#{gem.name}`](https://rubygems.org/gems/#{gem.name}/versions/#{gem.newest})"
    name += " (transitive)" unless @direct.include?(gem.name)

    notes = []
    notes << "major" if gem.major?
    notes << "`Gemfile` requires `#{gem.requested}`" unless gem.allowed?
    update = "#{gem.installed} → #{gem.newest}"
    update += " (#{notes.join(", ")})" if notes.any?

    released = @released_at[gem]
    ready = released + COOL_OFF
    cool_off = ready <= @now ? "OK" : "until #{ready.strftime("%F")}"

    "| #{name} | #{update} | #{released.strftime("%F")} | #{cool_off} |"
  end
end
