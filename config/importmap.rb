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

# Audit pins. bin/importmap audit sends a package to the npm advisory API only
# from a line of this shape: the npm name, then "# @version". No code imports
# these names. Change the version here with the vendored file. Do not run
# bin/importmap update or pristine: both replace vendored files with other builds.
pin "basecoat-css", to: "basecoat.min.js", preload: false # @1.4.6
pin "three", to: "three-parts.js", preload: false # @0.187.0
pin "highlight.js", to: "highlight.min.js", preload: false # @11.13.0
pin "apexcharts", to: "apexcharts.min.js", preload: false # @8.10.1
pin "maplibre-gl", to: "maplibre-gl.js", preload: false # @6.23.0
pin "3d-force-graph", to: "3d-force-graph.min.js", preload: false # @1.80.3
