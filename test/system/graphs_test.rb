require "application_system_test_case"

class GraphsTest < ApplicationSystemTestCase
  test "the social graph draws once, also after Back" do
    visit "/social_nodes/graph"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    assert_selector "#graph3d [data-graph-label='alice']", text: "Alice Tan", count: 1, visible: :all, wait: 10
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path "/social_nodes/graph"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    assert_selector "#graph3d [data-graph-label='alice']", text: "Alice Tan", count: 1, visible: :all, wait: 10
    assert_no_browser_errors
  end

  test "leaving the social graph stops the reload" do
    visit "/social_nodes/graph"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    # A fetch with an aborted signal sends no request, so count the calls too.
    execute_script(<<~JS)
      const fetch = window.fetch
      window.graphLoads = 0
      window.fetch = (...args) => { if (String(args[0]).includes("/social_nodes/graph.json")) window.graphLoads++; return fetch(...args) }
    JS
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    sleep 0.5 # a request sent before the leave can still finish
    execute_script("window.graphLoads = 0")

    assert_equal 0, count_requests("/social_nodes/graph.json") { sleep 5.5 }
    assert_equal 0, evaluate_script("window.graphLoads")
    assert_no_browser_errors
  end

  test "a graph removed before the 3D library loads draws nothing" do
    visit "/docs"
    browser = page.driver.browser
    browser.execute_cdp("Network.setCacheDisabled", cacheDisabled: true)
    browser.network_conditions = { offline: false, latency: 1500, download_throughput: -1, upload_throughput: -1 }
    # Remove the graph as soon as the page renders, while the library is still
    # on its way. The setter counts the graphs built once the library sets its
    # global.
    execute_script(<<~JS)
      let library
      window.graphsBuilt = 0
      Object.defineProperty(window, "ForceGraph3D", {
        configurable: true,
        get: () => library,
        set: (value) => { library = new Proxy(value, { construct: (...args) => (window.graphsBuilt++, Reflect.construct(...args)) }) }
      })
      document.addEventListener("turbo:load", () => {
        if (location.pathname !== "/social_nodes/graph") return
        window.removedEarly = !window.ForceGraph3D
        document.querySelector("[data-controller=social-graph]").remove()
      })
      Turbo.visit("/social_nodes/graph")
    JS
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet if evaluate_script("window.removedEarly").nil? }
    assert evaluate_script("window.removedEarly"), "the 3D library loaded before the removal"

    loads = count_requests("/social_nodes/graph.json") do
      page.document.synchronize(15) { raise Capybara::ExpectationNotMet unless evaluate_script("!!window.ForceGraph3D") }
      sleep 0.5
    end
    assert_equal 0, loads
    assert_equal 0, evaluate_script("window.graphsBuilt")
    assert_no_browser_errors
  ensure
    browser&.delete_network_conditions
    browser&.execute_cdp("Network.setCacheDisabled", cacheDisabled: false)
  end

  test "the panes of both 3D views fade in" do
    %w[/social_nodes/graph /embeddings].each do |path|
      visit path
      assert_selector "#detail canvas", count: 1, wait: 10
      assert_equal "pane-in", evaluate_script("getComputedStyle(document.querySelector('#detail header')).animationName"), path
    end
    assert_no_browser_errors
  end

  # The frame click caches the page with the graph still drawn, so Back
  # brings a copy of the old canvas.
  test "Back after a pane swap shows one social graph" do
    visit "/social_nodes/graph"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    assert_selector "#graph3d [data-graph-label='alice']", text: "Alice Tan", count: 1, visible: :all, wait: 10
    # The cached copy keeps this mark. A canvas or label drawn after Back lacks it.
    execute_script("document.querySelectorAll('#graph3d canvas, #graph3d [data-graph-label]').forEach((el) => { el.dataset.cached = '' })")
    execute_script("window.loads = 0; document.addEventListener('turbo:load', () => window.loads++)")
    find("#list-pane a[href^='/social_nodes/']:not([href*=graph]):not([href*='?'])", match: :first).click
    assert_no_selector "#graph3d"
    # Back before Turbo ends the pane visit only changes the URL, with the old
    # inline script too. Wait for the visit to end.
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("window.loads") >= 1 }
    go_back
    assert_current_path "/social_nodes/graph"
    assert_selector "#graph3d canvas:not([data-cached])", count: 1, wait: 10
    assert_no_selector "#graph3d canvas[data-cached]"
    assert_selector "#graph3d [data-graph-label='alice']:not([data-cached])", text: "Alice Tan", count: 1, visible: :all, wait: 10
    assert_no_selector "#graph3d [data-graph-label][data-cached]", visible: :all
    assert_no_browser_errors
  end

  test "the vector space draws once, also after Back" do
    visit "/embeddings"
    assert_selector "#vector3d canvas", count: 1, wait: 10
    assert_selector "#vector3d-hits li", minimum: 1
    assert_selector "#vector3d [data-graph-label='__query']", text: "query", count: 1, visible: :all
    # The cached copy keeps these marks. A canvas, labels and hits drawn after Back lack them.
    execute_script("document.querySelectorAll('#vector3d canvas, #vector3d [data-graph-label], #vector3d-hits li').forEach((el) => { el.dataset.cached = '' })")
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path "/embeddings"
    assert_selector "#vector3d canvas:not([data-cached])", count: 1, wait: 10
    assert_no_selector "#vector3d canvas[data-cached]"
    assert_no_selector "#vector3d-hits li[data-cached]"
    assert_selector "#vector3d [data-graph-label='__query']:not([data-cached])", text: "query", count: 1, visible: :all, wait: 10
    assert_no_selector "#vector3d [data-graph-label][data-cached]", visible: :all
    assert_selector "#vector3d-hits li", minimum: 1
    assert_no_browser_errors
  end

  test "the vector space draws and a slider runs a search" do
    visit "/embeddings"
    assert_selector "#vector3d canvas", count: 1, wait: 10
    assert_selector "#vector3d-hits li", minimum: 1
    searches = count_requests("/embeddings/search") do
      find("#vector3d-systems").set(0.5)
      assert_selector "label[for=vector3d-systems] code", text: "0.5"
      assert_text(/Query \[0\.50, /)
    end
    assert_operator searches, :>=, 1
    assert_no_browser_errors
  end

  test "the social graph lights one link per hop of the shortest path" do
    path = SocialNode.shortest_path("alice", "lena")
    assert_operator path.size, :>, 1, "the seeds hold a path from alice to lena"
    visit "/social_nodes/graph?a=alice&b=lena"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    lit = nil
    40.times do
      lit = evaluate_script(<<~JS)
        (() => {
          const el = document.querySelector("[data-controller~='social-graph']")
          const ctl = el && Stimulus.getControllerForElementAndIdentifier(el, "social-graph")
          const graph = ctl?.graph
          const data = graph?.graphData()
          if (!data?.links.length) return null
          // A particle wider than the lit link shows outside it.
          const drawn = data.links.filter((link) => ctl.lit(link) && graph.linkWidth()(link) > 0 && graph.linkDirectionalParticles()(link) === 3)
          return [drawn.length, data.nodes.filter((node) => ctl.lit(node)).length, graph.linkDirectionalParticleWidth() > graph.linkWidth()(drawn[0])]
        })()
      JS
      break if lit
      sleep 0.25
    end
    assert_equal [ path.size - 1, path.size, true ], lit
    assert_no_browser_errors
  end

  test "community mode colours each person by their Louvain community" do
    groups = SocialNode.communities[:groups]
    visit "/social_nodes/graph?color=community"
    assert_selector "#graph3d canvas", count: 1, wait: 10
    colors = nil
    40.times do
      colors = evaluate_script(<<~JS)
        (() => {
          const el = document.querySelector("[data-controller~='social-graph']")
          const graph = el && Stimulus.getControllerForElementAndIdentifier(el, "social-graph")?.graph
          const nodes = graph?.graphData().nodes
          if (!nodes?.length) return null
          return Object.fromEntries(nodes.map((node) => [node.id, graph.nodeColor()(node)]))
        })()
      JS
      break if colors
      sleep 0.25
    end
    theme = evaluate_script("document.documentElement.classList.contains('dark')") ? :dark : :light
    slots = SocialNodesHelper::COMMUNITY_COLORS[theme]
    assert_operator groups.size, :>=, slots.size, "the seeds hold three teams"
    groups.first(slots.size).each_with_index do |ids, i|
      assert_equal [ slots[i] ], colors.values_at(*ids).uniq, "community #{i + 1}"
    end
    assert_no_browser_errors
  end

  test "both 3D views draw a floor with stems and a hull per node, fogged in the page colour" do
    visit "/social_nodes/graph"
    assert_stage "social-graph"
    # A Turbo visit keeps both three.js copies loaded, so their counters run on.
    find("#sidebar a[href='/embeddings']").click
    assert_current_path "/embeddings"
    assert_stage "vector-space"
    assert_no_browser_errors
  end

  test "a crowded 3D view labels 100 nodes, the kept and the largest first" do
    visit "/social_nodes/graph?a=alice&b=lena"
    assert_selector "#graph3d [data-graph-label='alice']", count: 1, visible: :all, wait: 10
    path = SocialNode.shortest_path("alice", "lena")
    labels, drawn = evaluate_script(<<~JS)
      (() => {
        const ctl = Stimulus.getControllerForElementAndIdentifier(document.querySelector("[data-controller~='social-graph']"), "social-graph")
        const people = ctl.graph.graphData().nodes
        const crowd = Array.from({ length: 300 }, (_, i) => ({ id: `crowd${i}`, name: `Crowd ${i}`, size: 100 + i }))
        ctl.stage.tag([...people, ...crowd], (node) => node.name)
        return [[...document.querySelectorAll("#graph3d [data-graph-label]")].map((el) => el.dataset.graphLabel), people.length]
      })()
    JS
    assert_operator drawn, :<, 100
    assert_equal 100, labels.size
    assert_equal path.sort, labels.first(path.size).sort
    assert_equal "crowd299", labels[path.size]
    assert_no_browser_errors
  end

  private

  def assert_stage(name)
    fog, stems, nodes, hulls, shared, hull_colors, hull_parts = stage(name)
    # The vector space draws no stems for the origin and the three axis marks.
    assert_equal 2 * (name == "vector-space" ? nodes - 4 : nodes), stems, name
    assert_equal nodes, hulls, name
    assert_equal 2, hull_parts, "#{name}: one hull geometry and one hull material"
    assert_equal [ page_ground ], hull_colors, name
    # The library's three.js and three-parts each number geometries and
    # materials from 0, and the renderer caches by those numbers.
    assert_empty shared, "#{name}: ids drawn by both three.js copies"
    assert_equal page_ground, fog, name
    execute_script("nodedbTheme.toggle()")
    after = stage(name)
    assert_equal page_ground, after.first, "#{name} after a theme change"
    assert_equal [ page_ground ], after[5], "#{name} hull after a theme change"
    execute_script("nodedbTheme.toggle()")
  end

  # [fog colour, stem vertices drawn, node count, hull count, ids both three.js
  # copies draw, hull colours, hull geometries and materials] once the floor
  # and the stems draw.
  def stage(name)
    script = <<~JS
      (() => {
        const el = document.querySelector("[data-controller~='#{name}']")
        const graph = el && Stimulus.getControllerForElementAndIdentifier(el, "#{name}")?.graph
        const stems = graph?.scene().getObjectByName("stems")
        const shown = ["stems", "floor-rings", "floor-horizon"].every((name) => graph?.scene().getObjectByName(name)?.visible)
        if (!graph?.scene().fog || !shown || !stems.geometry.drawRange.count) return null
        const ours = new Set(["stems", "floor-rings", "floor-horizon", "hull"])
        const ids = { true: new Set(), false: new Set() }
        let hulls = 0
        const hullColors = new Set(), hullParts = new Set()
        graph.scene().traverse((object) => {
          if (object.name === "hull") {
            hulls++
            hullColors.add("#" + object.material.color.getHexString())
            hullParts.add("geometry " + object.geometry.id).add("material " + object.material.id)
          }
          if (!object.geometry) return
          const mine = ours.has(object.name)
          ids[mine].add("geometry " + object.geometry.id)
          for (const material of [object.material].flat()) ids[mine].add("material " + material.id)
        })
        if (!hulls) return null // the stems can draw a frame before the nodes
        const shared = [...ids.true].filter((id) => ids.false.has(id))
        return ["#" + graph.scene().fog.color.getHexString(), stems.geometry.drawRange.count, graph.graphData().nodes.length, hulls, shared, [...hullColors], hullParts.size]
      })()
    JS
    page.document.synchronize(30, errors: [ Capybara::ExpectationNotMet ]) do
      evaluate_script(script) || raise(Capybara::ExpectationNotMet, "no floor yet in #{name}")
    end
  end

  # The page background as #rrggbb: white in light mode, Basecoat's near-black in dark.
  def page_ground
    evaluate_script("document.documentElement.classList.contains('dark')") ? "#0a0a0a" : "#ffffff"
  end
end
