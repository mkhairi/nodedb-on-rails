require "test_helper"

# Tests share the `default` database with development, so the test run
# must never purge it and reload db/schema.rb.
class TestSchemaConfigTest < ActiveSupport::TestCase
  test "the test environment does not maintain the test schema" do
    assert_equal false, ActiveRecord.maintain_test_schema
  end
end
