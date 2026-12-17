// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
// Basecoat first, as its deferred script ran before Turbo.
import "basecoat"
import "@hotwired/turbo-rails"
import "controllers"
