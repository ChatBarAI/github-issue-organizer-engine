module GithubIssueOrganizerEngine
  # Aggregates a commit activity snapshot into weekly stacked series for display.
  class CommitActivityChart
    GROUPS = %w[developer repository].freeze
    METRICS = %w[commits lines].freeze
    STYLES = %w[bars pie].freeze
    DEFAULT_WEEKS = 52
    MAX_WEEKS = 520
    MAX_SERIES = 9
    MAX_HIDDEN = 100
    COLORS = %w[#3b82f6 #f97316 #10b981 #8b5cf6 #ef4444 #06b6d4 #f59e0b #ec4899 #84cc16].freeze
    OTHERS_COLOR = "#94a3b8".freeze

    # account_counts: weekly values per GitHub account, only for a developer whose commits
    # came from more than one account (combined IDs in Settings).
    Series = Struct.new(:label, :color, :counts, :total, :account_counts, keyword_init: true) do
      def account_totals
        Array(account_counts).to_h { |account, values| [ account, values.sum ] }
      end
    end
    HiddenSeries = Struct.new(:label, :total, keyword_init: true)
    # hidden: requested labels (developer IDs or repositories) that exist in the snapshot;
    # hidden_series: those labels with their period totals, for the legend.
    Result = Struct.new(:weeks, :series, :totals, :maximum, :group, :metric, :style,
      :requested_weeks, :fixed_start, :from, :to, :rounded, :truncated, :commits, :additions, :deletions,
      :inactive_developer_ids, :hidden, :hidden_series, keyword_init: true)

    def self.normalize_group(value) = GROUPS.include?(value) ? value : GROUPS.first
    def self.normalize_metric(value) = METRICS.include?(value) ? value : METRICS.first
    def self.normalize_weeks(value) = value.to_i.between?(1, MAX_WEEKS) ? value.to_i : DEFAULT_WEEKS
    def self.normalize_style(value) = STYLES.include?(value) ? value : STYLES.first

    def self.normalize_hidden(value)
      Array(value).map { |label| label.to_s.strip }.reject(&:empty?).uniq.first(MAX_HIDDEN)
    end

    def self.parse_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end

    # weeks: how many whole weeks to show.
    # from: start date, moved back to the start of its Sunday-Saturday week. Without it the
    # period ends with the week of the refresh. Periods never extend past that week.
    # hidden: developer IDs or repositories (matching the group) left out of the chart
    # and the totals; the legend lists them so they can be shown again.
    def initialize(snapshot:, group: nil, metric: nil, style: nil, weeks: nil, from: nil, hidden: nil)
      @snapshot = snapshot
      @group = self.class.normalize_group(group)
      @metric = self.class.normalize_metric(metric)
      @requested_weeks = self.class.normalize_weeks(weeks)
      @style = self.class.normalize_style(style)
      @from = self.class.parse_date(from)
      @requested_hidden = self.class.normalize_hidden(hidden)
    end

    def call
      weeks = week_starts
      index = weeks.each_with_index.to_h { |week, position| [ week.iso8601, position ] }
      period_rows = Array(@snapshot.weeks).select { |row| index.key?(row["week"]) }
      hidden = Array(@snapshot.weeks).map { |row| key_for(row) }.uniq.select { |key| hidden?(key) }.sort_by(&:downcase)
      rows = period_rows.reject { |row| hidden?(key_for(row)) }

      by_key = Hash.new { |hash, key| hash[key] = Array.new(weeks.size, 0) }
      by_account = Hash.new { |hash, key| hash[key] = Hash.new { |accounts, account| accounts[account] = Array.new(weeks.size, 0) } }
      rows.each do |row|
        key = key_for(row)
        by_key[key][index.fetch(row["week"])] += value(row)
        next unless @group == "developer"

        account = (row["account"].presence || row["developer_id"]).to_s
        by_account[key][account][index.fetch(row["week"])] += value(row)
      end

      ranked = by_key.map { |label, counts| [ label, counts, counts.sum ] }
        .reject { |_, _, total| total.zero? }
        .sort_by { |label, _, total| [ -total, label.downcase ] }
      shown = ranked.size > MAX_SERIES ? ranked.first(MAX_SERIES - 1) : ranked
      series = shown.each_with_index.map do |(label, counts, total), position|
        Series.new(label: label, color: COLORS[position], counts: counts, total: total,
          account_counts: account_split(by_account.fetch(label, {}), label))
      end
      folded = ranked.drop(shown.size)
      unless folded.empty?
        counts = folded.map { |_, values, _| values }.transpose.map(&:sum)
        series << Series.new(label: "Others (#{folded.size})", color: OTHERS_COLOR, counts: counts, total: counts.sum)
      end

      totals = weeks.each_index.map { |position| series.sum { |entry| entry.counts[position] } }
      active = period_rows.select { |row| row["commits"].to_i.positive? }.map { |row| row["developer_id"] }.uniq
      hidden_series = hidden.map do |label|
        HiddenSeries.new(label: label, total: period_rows.select { |row| key_for(row) == label }.sum { |row| value(row) })
      end

      Result.new(
        weeks: weeks, series: series, totals: totals, maximum: [ totals.max.to_i, 1 ].max,
        group: @group, metric: @metric, style: @style,
        requested_weeks: @requested_weeks, fixed_start: !@from.nil?,
        from: weeks.first, to: weeks.last + 6,
        rounded: !@from.nil? && @from != weeks.first,
        truncated: weeks.size < @requested_weeks,
        commits: rows.sum { |row| row["commits"].to_i },
        additions: rows.sum { |row| row["additions"].to_i },
        deletions: rows.sum { |row| row["deletions"].to_i },
        inactive_developer_ids: Array(@snapshot.developer_ids) - active,
        hidden: hidden, hidden_series: hidden_series
      )
    end

    private

    def key_for(row)
      (@group == "developer" ? row["developer_id"] : row["repository"]).to_s
    end

    def hidden?(key)
      @requested_hidden.any? { |label| label.casecmp?(key) }
    end

    # GitHub reports contributor weeks starting on Sunday (UTC).
    def week_starts
      latest = @snapshot.captured_at.utc.to_date.beginning_of_week(:sunday)
      first = @from ? [ @from.beginning_of_week(:sunday), latest ].min : latest - 7 * (@requested_weeks - 1)
      last = [ first + 7 * (@requested_weeks - 1), latest ].min
      Array.new(((last - first) / 7).to_i + 1) { |offset| first + 7 * offset }
    end

    # Accounts with activity in the period, primary ID first, then by total. Nothing is
    # returned when only one account contributed, as there is no split to show.
    def account_split(accounts, label)
      active = accounts.select { |_, counts| counts.sum.positive? }
      return nil if active.size < 2

      active.sort_by { |account, counts| [ account.casecmp?(label) ? 0 : 1, -counts.sum, account.downcase ] }
    end

    def value(row)
      return row["commits"].to_i if @metric == "commits"

      row["additions"].to_i + row["deletions"].to_i
    end
  end
end
