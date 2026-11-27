require_relative "../../test_helper"
require_relative "../../../app/services/github_issue_organizer_engine/timeline_rescheduler"
require_relative "../../../app/services/github_issue_organizer_engine/timeline_item_mover"

module GithubIssueOrganizerEngine
  class TimelineItemMoverTest < Minitest::Test
    FakeItem = Struct.new(
      :id,
      :developer_id,
      :starts_on,
      :position,
      :work_segments,
      :manually_assigned,
      :effort_hours,
      :ends_on,
      :developer_position,
      :pinned_starts_at,
      keyword_init: true
    ) do
      def update!(attributes)
        attributes.each { |name, value| public_send("#{name}=", value) }
      end
    end

    FakeTimeline = Struct.new(:developer_ids, :items, :starts_on, :unavailabilities, :manual_only_developer_ids,
      keyword_init: true) do
      def transaction
        yield
      end
    end

    def test_moves_an_issue_to_an_explicit_position_without_allowing_reassignment
      first = fake_item(1, "developer-a", 1)
      second = fake_item(2, "developer-a", 2)
      third = fake_item(3, "developer-b", 3)
      timeline = FakeTimeline.new(
        developer_ids: [ "developer-a", "developer-b" ],
        items: [ first, second, third ]
      )
      rescheduler = Object.new.tap { |object| object.define_singleton_method(:call) { timeline } }
      rescheduler_arguments = nil

      TimelineRescheduler.stub(:new, ->(**arguments) { rescheduler_arguments = arguments; rescheduler }) do
        TimelineItemMover.new(
          timeline: timeline,
          item: first,
          developer_id: "developer-b",
          before_item_id: third.id
        ).call
      end

      assert_equal "developer-b", first.developer_id
      assert_equal true, first.manually_assigned
      assert_equal false, rescheduler_arguments.fetch(:allow_reassignment)
      assert_equal [ 2, 1, 3 ], rescheduler_arguments.fetch(:ordered_item_ids)
    end

    def test_rejects_a_developer_outside_the_timeline
      timeline = FakeTimeline.new(
        developer_ids: [ "developer-a" ],
        items: [ fake_item(1, "developer-a", 1) ]
      )

      error = assert_raises(ArgumentError) do
        TimelineItemMover.new(
          timeline: timeline,
          item: timeline.items.first,
          developer_id: "developer-b"
        ).call
      end

      assert_equal "Unknown timeline developer", error.message
    end

    def test_dropping_in_the_same_queue_position_still_reschedules_to_close_gaps
      first = fake_item(1, "developer-a", 1)
      second = fake_item(2, "developer-a", 2)
      timeline = FakeTimeline.new(
        developer_ids: [ "developer-a" ],
        items: [ first, second ]
      )

      called = false
      rescheduler = Object.new
      rescheduler.define_singleton_method(:call) { timeline }
      TimelineRescheduler.stub(:new, ->(**arguments) { called = true; assert_equal [1, 2], arguments[:ordered_item_ids]; rescheduler }) do
        result = TimelineItemMover.new(
          timeline: timeline,
          item: first,
          developer_id: "developer-a",
          before_item_id: second.id
        ).call

        assert_same timeline, result
      end

      assert_equal "developer-a", first.developer_id
      assert called
      assert_equal true, first.manually_assigned
    end

    def test_moves_into_vacant_past_hours_without_rescheduling_other_issues
      moving = fake_item(1, "developer-a", 1)
      moving.effort_hours = 8
      other = fake_item(2, "developer-a", 2)
      other.starts_on = Date.new(2026, 9, 10)
      other.ends_on = other.starts_on
      timeline = FakeTimeline.new(developer_ids: ["developer-a"], items: [moving, other],
        starts_on: Date.new(2026, 9, 10), unavailabilities: [])

      TimelineRescheduler.stub(:new, ->(**) { flunk "past moves must not reschedule other work" }) do
        TimelineItemMover.new(timeline: timeline, item: moving, developer_id: "developer-a",
          starts_at: "2026-09-04T13:00:00+00:00").call
      end
      assert_equal Date.new(2026, 9, 4), moving.starts_on
      assert_equal Date.new(2026, 9, 7), moving.ends_on
      assert_equal "2026-09-07T13:00:00+00:00", moving.work_segments.last.fetch("ends_at")
      assert_equal Date.new(2026, 9, 10), other.starts_on
      assert moving.manually_assigned
    end

    def test_rejects_overlap_including_carried_history_and_unavailability
      moving = fake_item(1, "developer-a", 1)
      moving.effort_hours = 8
      occupied = fake_item(2, "developer-a", 2)
      occupied.starts_on = Date.new(2026, 9, 7)
      occupied.work_segments = [{"starts_at" => "2026-09-07T09:00:00+00:00", "ends_at" => "2026-09-07T17:00:00+00:00"}]
      period = Struct.new(:developer_id, :starts_at, :ends_at).new("developer-a",
        DateTime.iso8601("2026-09-07T13:00:00+00:00"), DateTime.iso8601("2026-09-07T14:00:00+00:00"))
      [[occupied], []].each do |other_items|
        timeline = FakeTimeline.new(developer_ids: ["developer-a"], items: [moving, *other_items],
          starts_on: Date.new(2026, 9, 10), unavailabilities: other_items.empty? ? [period] : [])
        original_date = moving.starts_on
        assert_raises(ArgumentError) do
          TimelineItemMover.new(timeline: timeline, item: moving, developer_id: "developer-a",
            starts_at: "2026-09-07T09:00:00+00:00").call
        end
        assert_equal original_date, moving.starts_on
      end
    end

    def test_returns_a_past_issue_to_its_future_gap_without_rescheduling_others
      moving = fake_item(1, "developer-a", 1)
      moving.effort_hours = 8
      moving.starts_on = Date.new(2026, 9, 7)
      moving.work_segments = [{"starts_at" => "2026-09-07T09:00:00+00:00", "ends_at" => "2026-09-07T17:00:00+00:00"}]
      other = fake_item(2, "developer-a", 2)
      other.starts_on = other.ends_on = Date.new(2026, 9, 15)
      other.work_segments = [{"starts_at" => "2026-09-15T09:00:00+00:00", "ends_at" => "2026-09-15T17:00:00+00:00"}]
      timeline = FakeTimeline.new(developer_ids: ["developer-a"], items: [moving, other],
        starts_on: Date.new(2026, 9, 11), unavailabilities: [])
      original_other = other.to_h.deep_dup
      TimelineRescheduler.stub(:new, ->(**) { flunk "placing into a gap must not shift other work" }) do
        TimelineItemMover.new(timeline: timeline, item: moving, developer_id: "developer-a",
          starts_at: "2026-09-14T09:00:00+00:00").call
      end
      assert_equal Date.new(2026, 9, 14), moving.starts_on
      assert_equal Date.new(2026, 9, 14), moving.ends_on
      assert_equal 1, moving.work_segments.length
      assert_equal original_other, other.to_h

      original_moving = moving.to_h.deep_dup
      assert_raises(ArgumentError) do
        TimelineItemMover.new(timeline: timeline, item: moving, developer_id: "developer-a",
          starts_at: "2026-09-15T09:00:00+00:00").call
      end
      assert_equal original_moving, moving.to_h
      assert_equal original_other, other.to_h
    end

    def test_slot_drop_pins_start_time_only_for_manual_only_developers
      lead_item = fake_item(1, "developer-a", 1)
      lead_item.effort_hours = 4
      auto_item = fake_item(2, "developer-a", 2)
      auto_item.effort_hours = 4
      timeline = FakeTimeline.new(developer_ids: ["developer-a", "lead"], manual_only_developer_ids: ["lead"],
        items: [lead_item, auto_item], starts_on: Date.new(2026, 9, 1), unavailabilities: [])

      TimelineItemMover.new(timeline: timeline, item: lead_item, developer_id: "lead",
        starts_at: "2026-09-14T09:00:00+00:00").call
      TimelineItemMover.new(timeline: timeline, item: auto_item, developer_id: "developer-a",
        starts_at: "2026-09-15T09:00:00+00:00").call

      assert_equal DateTime.iso8601("2026-09-14T09:00:00+00:00"), lead_item.pinned_starts_at
      assert_nil auto_item.pinned_starts_at
    end

    def test_queue_move_clears_a_pinned_start_time
      item = fake_item(1, "lead", 1)
      item.pinned_starts_at = DateTime.iso8601("2026-09-14T09:00:00+00:00")
      timeline = FakeTimeline.new(developer_ids: ["developer-a", "lead"], manual_only_developer_ids: ["lead"],
        items: [item], starts_on: Date.new(2026, 9, 1), unavailabilities: [])
      rescheduler = Object.new.tap { |object| object.define_singleton_method(:call) { timeline } }

      TimelineRescheduler.stub(:new, ->(**) { rescheduler }) do
        TimelineItemMover.new(timeline: timeline, item: item, developer_id: "lead").call
      end

      assert_nil item.pinned_starts_at
    end

    private

    def fake_item(id, developer_id, position)
      FakeItem.new(
        id: id,
        developer_id: developer_id,
        starts_on: Date.new(2026, 8, 28) + position,
        position: position,
        work_segments: [],
        manually_assigned: false
      )
    end
  end
end
