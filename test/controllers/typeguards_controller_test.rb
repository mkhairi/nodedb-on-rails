require "test_helper"

# Typeguards + schema graduation: a schemaless profiles collection with a
# typeguard, graduated to document_strict with CONVERT COLLECTION. Each
# test starts from a fresh schemaless collection.
class TypeguardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    TypeguardDemo.reset!
  end

  test "GET /typeguards renders the use-case panel with the typeguard DDL" do
    get typeguards_path
    assert_response :success
    assert_select "#use-case pre code", text: /CREATE TYPEGUARD ON profiles/
  end

  test "GET /typeguards renders the split, the typeguard table and the graduate button" do
    get typeguards_path
    assert_response :success
    assert_split detail: /Use case/
    assert_select "#detail table", text: /email/
    assert_select "#detail form[action=?]", graduate_typeguards_path
    assert_select "#list-pane form input[name=email]"
  end

  test "a valid profile is added and listed" do
    post typeguards_path, params: { email: "alice@example.com", age: "30" }
    assert_response :redirect
    follow_redirect!
    assert_select "#list-pane", text: /alice@example.com/
    assert_equal 1, TypeguardDemo.count
  end

  test "a write missing the required email is rejected with the error" do
    post typeguards_path, params: { email: "", age: "5" }
    follow_redirect!
    assert_match(/Rejected/, response.body)
    assert_match(/required/i, response.body)
    assert_equal 0, TypeguardDemo.count
  end

  test "a non-integer age is rejected as a type violation" do
    post typeguards_path, params: { email: "a@b.com", age: "old" }
    follow_redirect!
    assert_match(/must be INT/i, response.body)
    assert_equal 0, TypeguardDemo.count
  end

  test "an email failing the CHECK is rejected" do
    post typeguards_path, params: { email: "notanemail", age: "20" }
    follow_redirect!
    assert_match(/CHECK/i, response.body)
    assert_equal 0, TypeguardDemo.count
  end

  test "graduate converts the collection to strict and shows the columns" do
    post typeguards_path, params: { email: "a@b.com", age: "20" }
    post graduate_typeguards_path
    assert_response :redirect
    follow_redirect!
    assert TypeguardDemo.strict?
    assert_select "#detail", text: /Graduated to/
    assert_select "#detail table", text: /email/
    assert_select "#detail form[action=?]", reset_typeguards_path
  end

  test "reset returns a graduated collection to schemaless" do
    post graduate_typeguards_path
    assert TypeguardDemo.strict?
    post reset_typeguards_path
    assert_not TypeguardDemo.strict?
    follow_redirect!
    assert_select "#detail form[action=?]", graduate_typeguards_path
  end
end
