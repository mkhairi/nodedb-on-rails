require "test_helper"

# The Code dialog of the demo pages. No test here needs the daemon.
class SourcesTest < ActionDispatch::IntegrationTest
  DEMOS = SourcesController::DEMOS

  test "the map holds every demo controller, model and migration, and no other file" do
    listed = DEMOS.keys.flat_map { |demo| SourcesController.files(demo).map(&:last) }
    skipped = %w[app/controllers/application_controller.rb app/controllers/pages_controller.rb
                 app/controllers/sources_controller.rb app/models/application_record.rb]
    on_disk = Dir.glob("{app/controllers,app/models,db/migrate}/*.rb", base: Rails.root) - skipped
    assert_equal on_disk.sort, listed.uniq.sort
  end

  DEMOS.each_key do |demo|
    test "/source/#{demo} shows its files as they are on disk" do
      get source_path(demo)
      assert_response :success
      assert_select "main .sticky button[aria-controls=sidebar]", 1
      assert_select "#source-dialog", 0
      paths = SourcesController.files(demo).map(&:last)
      assert_equal paths.map { |path| Rails.root.join(path).read }, css_select("turbo-frame#source pre code").map(&:text)
    end
  end

  test "a frame request gets the code without the page around it" do
    get source_path("pickups"), headers: { "Turbo-Frame" => "source" }
    assert_response :success
    assert_select "turbo-frame#source pre", 3
    assert_select "#sidebar", 0
  end

  test "a name outside the map is not found" do
    %w[pages application sources nope ..%2Fmodels%2Farticle].each do |name|
      get "/source/#{name}"
      assert_response :not_found, name
    end
  end

  test "docs has no Code button, and each code block names a language with a grammar" do
    get docs_path
    assert_select "#source-dialog", 0
    pins = Rails.application.importmap.packages.keys
    blocks = css_select("pre code")
    assert_predicate blocks, :any?
    blocks.each { |code| assert_includes pins, code["class"].to_s.sub("language-", "highlight-"), code.text }
  end

  test "every code block in the views names its language, or is known to be no code" do
    plain = %w[sparse_docs/show audit_logs/show pickups/index stored_files/show tenants/session_error rls/session_error
               embeddings/show kv_sessions/show]
    bare = Dir.glob("**/*.erb", base: Rails.root.join("app/views")).select do |path|
      Rails.root.join("app/views", path).read.match?(/<pre[^>]*><code>/)
    end
    assert_equal plain.sort, bare.map { |path| path.delete_suffix(".html.erb") }.sort
  end
end
