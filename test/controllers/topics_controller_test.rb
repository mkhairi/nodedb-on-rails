require "test_helper"

# The topic page over a run-unique topic, schedule and collection, so the
# tests leave no message pending in the demo topic. The groups keep the
# demo's names.
class TopicsControllerTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  setup do
    skip_if_daemon_down!
    tag = SecureRandom.hex(3)
    @demo = Dispatch.new(topic: "ct_#{tag}", groups: %w[billing audit], schedule: "chb_#{tag}", beats: "cbeats_#{tag}")
    ActiveRecord::Base.connection.execute("CREATE COLLECTION #{@demo.beats}")
    Dispatch.instance_variable_set(:@demo, @demo)
  end

  teardown do
    Dispatch.instance_variable_set(:@demo, nil)
    @demo&.drop!
  end

  test "GET /topics shows each group's pending messages and the heartbeats" do
    get topics_path
    assert_response :success
    assert_split detail: /Use case/
    Dispatch.demo.groups.each { |group| assert_select "#group-#{group}" }
    assert_select "#schedule dl code", text: "* * * * *"
    assert_select "#use-case pre code", text: /CREATE SCHEDULE #{@demo.schedule} CRON/
  end

  test "publish, then commit one group through that message" do
    text = "smoke #{SecureRandom.hex(3)}"
    post publish_topics_path, params: { message: text }
    assert_redirected_to topics_path
    follow_redirect!
    assert_select "#group-billing", text: /#{text}/
    assert_select "#group-audit", text: /#{text}/

    message = Dispatch.demo.pending("billing").find { |m| m.text == text }
    post commit_topics_path, params: { group: "billing", sequence: message.sequence }
    assert_redirected_to topics_path
    follow_redirect!
    assert_select "#group-billing", text: /#{text}/, count: 0
    assert_select "#group-audit", text: /#{text}/
  end

  test "a bad message or a bad commit shows why" do
    post publish_topics_path, params: { message: "" }
    follow_redirect!
    assert_select "[role=alert]", text: /Write a message/
    post commit_topics_path, params: { group: "billing", sequence: "0:99999:999" }
    follow_redirect!
    assert_select "[role=alert]", text: /is not pending for billing/
    post commit_topics_path, params: { group: [ "x" ], sequence: "1" }
    follow_redirect!
    assert_select "[role=alert]", text: /Unknown consumer group/
  end
end
