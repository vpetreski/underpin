require "prism"

module Underpin
  # Finds the integers written in the traced code. Not part of the core: ruby.wasm has no Prism, so a page is
  # given these numbers instead.
  module Sources
    @integers = {}

    module_function

    # The files whose methods or blocks ran. Found by watching, so that a helper cannot be forgotten.
    def ran
      paths = {}
      watch = TracePoint.new(:call, :b_call) { |point| paths[point.path] = true }
      watch.enable(target_thread: Thread.current) { yield }
      paths.keys.reject { |path| path.start_with?(NotProvable::LIBRARY) }.select { |path| File.file?(path) }
    end

    def integers(paths)
      paths.flat_map { |path| integers_in(File.read(path), path) }.uniq
    end

    # Kept by the bytes of the file, because one rulebook after another is traced with the same code.
    def integers_in(source, path)
      @integers[source] ||= begin
        parsed = Prism.parse(source)
        raise ArgumentError, "#{path} cannot be parsed" unless parsed.success?
        collect(parsed.value).uniq
      end
    end

    def collect(node, found = [])
      found << node.value if node.is_a?(Prism::IntegerNode)
      node.compact_child_nodes.each { |child| collect(child, found) }
      found
    end
    private_class_method :integers_in, :collect
  end
end
