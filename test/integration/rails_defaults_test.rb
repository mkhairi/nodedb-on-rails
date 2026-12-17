require "test_helper"

# The skeleton matches `rails new`: health check, error pages, Action Cable,
# importmap, and the Rails-managed secret.
class RailsDefaultsTest < ActionDispatch::IntegrationTest
  test "the health check answers" do
    get "/up"
    assert_response :success
  end

  test "an old browser gets the stock 406 page" do
    get "/", headers: { "User-Agent" => "Mozilla/5.0 (Windows NT 6.1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/50.0.2661.102 Safari/537.36" }
    assert_response :not_acceptable
    assert_equal Rails.root.join("public/406-unsupported-browser.html").read, response.body
  end

  test "Action Cable is loaded and mounted" do
    assert_equal "test", ActionCable.server.config.cable["adapter"]
    assert_equal "/cable", Rails.application.config.action_cable.mount_path
    assert Rails.application.routes.routes.any? { |r| r.path.spec.to_s == "/cable" }, "no route mounts /cable"
  end

  test "the importmap pins Turbo, Stimulus and the controllers" do
    pins = JSON.parse(Rails.application.importmap.to_json(resolver: ActionController::Base.helpers))["imports"].keys
    assert_includes pins, "application"
    assert_includes pins, "@hotwired/turbo-rails"
    assert_includes pins, "@hotwired/stimulus"
    assert_includes pins, "controllers/hello_controller"
  end

  test "the secret key is not the old fixed fallback" do
    assert_not_equal "dev_only_secret_a" * 8, Rails.application.secret_key_base
  end
end
