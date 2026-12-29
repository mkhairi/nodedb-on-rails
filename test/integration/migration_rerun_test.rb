require "test_helper"

# bin/setup runs every migration on every run. A migration that creates more
# than one object checks each one, so a rerun raises nothing and creates what
# is missing.
class MigrationRerunTest < ActiveSupport::TestCase
  setup { skip_if_daemon_down! }

  {
    "003_create_metrics.rb"      => "CreateMetrics",
    "007_create_embeddings.rb"   => "CreateEmbeddings",
    "010_create_stored_files.rb" => "CreateStoredFiles",
    "019_create_rls_demo.rb"     => "CreateRlsDemo",
    "023_create_warehouse.rb"    => "CreateWarehouse"
  }.each do |file, const|
    test "#{file} runs again over its existing objects with no error" do
      load Rails.root.join("db/migrate", file)
      before = ActiveRecord::Base.connection.collections.sort
      ActiveRecord::Migration.suppress_messages { Object.const_get(const).new.migrate(:up) }
      assert_equal before, ActiveRecord::Base.connection.collections.sort
    end
  end
end
