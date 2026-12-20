require "test_helper"

# The schema-graduation service: typeguard validation on a schemaless
# collection, then CONVERT COLLECTION to strict.
class TypeguardDemoTest < ActiveSupport::TestCase
  setup do
    skip_if_daemon_down!
    TypeguardDemo.reset!
  end

  # dev and test share the default database; leave profiles schemaless.
  teardown { TypeguardDemo.reset! if native? ? nodedb_native_up? : nodedb_pgwire_up? }

  test "reset! creates a schemaless collection with its typeguard" do
    assert_not TypeguardDemo.strict?
    fields = TypeguardDemo.typeguards.map { |g| g["field"] }
    assert_equal %w[email age role], fields
  end

  test "add! accepts a valid profile" do
    assert_nil TypeguardDemo.add!("email" => "a@b.com", "age" => "25")
    assert_equal 1, TypeguardDemo.count
  end

  test "add! reports the missing required field" do
    error = TypeguardDemo.add!("email" => "", "age" => "25")
    assert_match(/required/i, error)
    assert_equal 0, TypeguardDemo.count
  end

  test "add! reports a type violation for a non-integer age" do
    error = TypeguardDemo.add!("email" => "a@b.com", "age" => "old")
    assert_match(/must be INT/i, error)
  end

  test "add! reports a CHECK violation" do
    error = TypeguardDemo.add!("email" => "notanemail", "age" => "25")
    assert_match(/CHECK/i, error)
  end

  test "add! applies the typeguard default for an omitted field" do
    TypeguardDemo.add!("email" => "a@b.com", "age" => "25")
    assert_equal "user", TypeguardDemo.rows.first["role"]
  end

  test "graduate! converts to strict and the guarded fields become columns" do
    TypeguardDemo.add!("email" => "a@b.com", "age" => "25")
    assert_nil TypeguardDemo.graduate!
    assert TypeguardDemo.strict?
    assert_includes TypeguardDemo.columns.map { |c| c["field"] }, "email"
  end

  test "a strict collection rejects an unknown field" do
    TypeguardDemo.graduate!
    assert TypeguardDemo.strict?
    error = assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.connection.execute("INSERT INTO profiles (id, email, stray) VALUES ('x', 'a@b.com', 'y')")
    end
    assert_match(/stray/, error.message)
  end

  test "add! reports an out-of-range age as a CHECK violation" do
    error = TypeguardDemo.add!("email" => "a@b.com", "age" => "999")
    assert_match(/CHECK failed on 'age'/, error)
  end

  test "a field outside the typeguard writes freely on the schemaless collection" do
    ActiveRecord::Base.connection.execute("INSERT INTO profiles (id, email, hobby) VALUES ('p1', 'a@b.com', 'chess')")
    assert_equal 1, TypeguardDemo.count
  end

  test "graduate! fails on a document with a field outside the typeguard and stays schemaless" do
    ActiveRecord::Base.connection.execute("INSERT INTO profiles (id, email, hobby) VALUES ('p2', 'a@b.com', 'chess')")
    assert TypeguardDemo.graduate!, "graduation reports an error"
    assert_not TypeguardDemo.strict?
  end
end
