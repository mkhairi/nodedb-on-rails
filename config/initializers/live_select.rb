# A development reload replaces LiveSelect. Its threads and connections end
# first, or each reload adds a listener. The next articles page starts one.
Rails.autoloaders.main.on_unload("LiveSelect") { |klass, _abspath| klass.stop }
