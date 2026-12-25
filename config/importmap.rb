# Pin npm packages by running ./bin/importmap

pin "application"
# Basecoat 1.4.6 dist/js/all.min.js, a script with no exports.
pin "basecoat", to: "basecoat.min.js"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin_all_from "app/javascript/helpers", under: "helpers"
# three.js r187 parts for the 3D graph floor and hulls. The file header names the build command.
pin "three-parts", preload: false
# highlight.js 11.13.0 and three grammars, unchanged from es/core.min.js and
# es/languages/*.min.js of npm @highlightjs/cdn-assets.
pin "highlight", to: "highlight.min.js", preload: false
pin "highlight-ruby", to: "highlight-ruby.min.js", preload: false
pin "highlight-sql", to: "highlight-sql.min.js", preload: false
pin "highlight-bash", to: "highlight-bash.min.js", preload: false
