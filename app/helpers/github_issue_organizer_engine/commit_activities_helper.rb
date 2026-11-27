module GithubIssueOrganizerEngine
  module CommitActivitiesHelper
    COMMIT_PLOT = { left: 44, right: 790, top: 20, bottom: 180 }.freeze

    def commit_activity_view_path(chart, **overrides)
      commit_activity_path(commit_activity_view_params(chart).merge(overrides).compact)
    end

    def commit_activity_view_params(chart)
      { style: chart.style, group: chart.group, metric: chart.metric, weeks: chart.requested_weeks,
        from: (chart.from.iso8601 if chart.fixed_start), hidden: chart.hidden.presence }.compact
    end

    # Hidden labels belong to one grouping, so switching group shows everything again.
    def commit_activity_group_path(chart, group)
      commit_activity_view_path(chart, group: group, hidden: (chart.hidden.presence if group == chart.group))
    end

    def commit_activity_toggle_path(chart, label)
      hidden = chart.hidden.any? { |entry| entry.casecmp?(label) } ? chart.hidden.reject { |entry| entry.casecmp?(label) } : chart.hidden + [ label ]
      commit_activity_view_path(chart, hidden: hidden.presence)
    end

    # Legend entry: clicking toggles the series; "Others" is an aggregate and is not a link.
    def commit_activity_legend_item(chart, label:, color:, total:, split: nil, hidden: false)
      swatch = tag.span(style: ("background: #{color}" unless hidden), aria: { hidden: true })
      content = safe_join([ swatch, commit_activity_series_label(label, split), tag.strong(number_with_delimiter(total)) ])
      return tag.li(content) if !hidden && label.start_with?("Others (")

      action = hidden ? "Show" : "Hide"
      tag.li(class: ("is-hidden" if hidden)) do
        link_to content, commit_activity_toggle_path(chart, label), class: "tif-commit-activity-toggle",
          title: "#{action} #{label} in the chart"
      end
    end

    # Pie legend label cell: a toggle link, except for the "Others" aggregate.
    def commit_activity_pie_label(chart, label:, color:, split: nil, hidden: false)
      swatch = tag.span(style: ("background: #{color}" unless hidden), aria: { hidden: true })
      content = safe_join([ swatch, commit_activity_series_label(label, split) ])
      return content if !hidden && label.start_with?("Others (")

      action = hidden ? "Show" : "Hide"
      link_to content, commit_activity_toggle_path(chart, label), class: "tif-commit-activity-toggle",
        title: "#{action} #{label} in the chart"
    end

    # Hidden fields for a GET form that keeps the current view; arrays become name[] fields.
    def commit_activity_hidden_fields(params)
      safe_join(params.flat_map do |name, value|
        Array(value).map { |item| hidden_field_tag(value.is_a?(Array) ? "#{name}[]" : name, item, id: nil) }
      end)
    end

    def commit_activity_period_label(chart)
      from_format = chart.from.year == chart.to.year ? "%-d %b" : "%-d %b %Y"
      "#{l chart.from, format: from_format} – #{l chart.to, format: "%-d %b %Y"}"
    end

    # Share of the period total for each series, as SVG pie slices centred at (cx, cy).
    def commit_activity_slices(chart, cx: 110, cy: 110, radius: 100)
      total = chart.series.sum(&:total).to_f
      return [] unless total.positive?

      angle = -Math::PI / 2
      chart.series.map do |entry|
        share = entry.total / total
        sweep = share * 2 * Math::PI
        start = [ cx + radius * Math.cos(angle), cy + radius * Math.sin(angle) ]
        angle += sweep
        finish = [ cx + radius * Math.cos(angle), cy + radius * Math.sin(angle) ]
        path = if share >= 0.9999
          nil
        else
          format("M%.2f %.2f L%.2f %.2f A%d %d 0 %d 1 %.2f %.2f Z",
            cx, cy, *start, radius, radius, sweep > Math::PI ? 1 : 0, *finish)
        end
        { label: entry.label, color: entry.color, total: entry.total, percent: (share * 100).round(1), path: path,
          split: commit_activity_account_split(entry) }
      end
    end

    # "persada21: 12 · ersad-sersada: 5" for a developer with combined accounts, either for
    # the whole period or for one week (position); nil when there is no split to show.
    def commit_activity_account_split(entry, position = nil)
      return if entry.account_counts.blank?

      parts = entry.account_counts.filter_map do |account, counts|
        value = position ? counts[position] : counts.sum
        "#{account}: #{number_with_delimiter value}" if value.positive?
      end
      parts.join(" · ") if parts.size > 1
    end

    # The primary ID, with the account split as a hover tooltip and as screen reader text.
    def commit_activity_series_label(label, split)
      return label unless split

      tag.span(class: "tif-commit-activity-split", title: split) do
        safe_join([ label, tag.span(" (#{split})", class: "tif-visually-hidden") ])
      end
    end

    def commit_activity_metric_label(metric)
      metric == "lines" ? "Lines changed" : "Commits"
    end

    def commit_activity_bars(chart)
      slot = (COMMIT_PLOT[:right] - COMMIT_PLOT[:left]).to_f / chart.weeks.size
      width = [ slot * 0.8, 1 ].max.round(2)
      height = COMMIT_PLOT[:bottom] - COMMIT_PLOT[:top]

      chart.weeks.each_with_index.flat_map do |week, position|
        base = COMMIT_PLOT[:bottom].to_f
        x = (COMMIT_PLOT[:left] + slot * position + (slot - width) / 2).round(2)
        chart.series.filter_map do |entry|
          count = entry.counts[position]
          next if count.zero?

          bar_height = height * count / chart.maximum.to_f
          base -= bar_height
          { x: x, y: base.round(2), width: width, height: bar_height.round(2), color: entry.color,
            label: entry.label, count: count, week: week, total: chart.totals[position],
            split: commit_activity_account_split(entry, position) }
        end
      end
    end

    def commit_activity_gridlines(chart)
      (0..4).map { |step| (chart.maximum * step / 4.0).ceil }.uniq.map do |value|
        { value: value, y: (COMMIT_PLOT[:bottom] - (COMMIT_PLOT[:bottom] - COMMIT_PLOT[:top]) * value / chart.maximum.to_f).round(2) }
      end
    end

    def commit_activity_ticks(chart)
      slot = (COMMIT_PLOT[:right] - COMMIT_PLOT[:left]).to_f / chart.weeks.size
      every = (chart.weeks.size / 8.0).ceil
      chart.weeks.each_with_index.select { |_, position| (chart.weeks.size - 1 - position) % every == 0 }.map do |week, position|
        { week: week, x: (COMMIT_PLOT[:left] + slot * (position + 0.5)).round(2) }
      end
    end
  end
end
