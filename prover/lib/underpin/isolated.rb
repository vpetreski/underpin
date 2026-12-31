require_relative "hidden_inputs"
require_relative "silent_operations"

module Underpin
  # The strict way to trace: in a forked process whose core classes are guarded. A prepended guard cannot be taken
  # out again, so it never happens in the process that asks. This is the mode for a proof that opens a lock.
  module Isolated
    module_function

    def run(schema, **options, &method)
      raise ArgumentError, "a block that calls the method is needed" unless method
      status, result = in_child do
        HiddenInputs.guard
        SilentOperations.guard
        schema.trace_constraint
        tree = Trace.run(schema, **options, &method)
        { root: tree.root, leaves: tree.leaves, literals: tree.literals, sources: tree.sources, replays: tree.replays }
      end
      case status
      when :done then Tree.new(schema:, method:, **result)
      when :refused then raise NotProvable.new(result.delete(:why), **result)
      else raise "the isolated trace failed: #{result}"
      end
    end

    def in_child
      reader, writer = IO.pipe(binmode: true)
      child = fork do
        reader.close
        writer.write(Marshal.dump(report { yield }))
        writer.close
      ensure
        # Without the exit handlers: those of the parent (a test runner, a server) must not run twice.
        exit!(0)
      end
      writer.close
      bytes = reader.read
      reader.close
      Process.wait(child)
      bytes.empty? ? [:failed, "the process ended without a result"] : Marshal.load(bytes)
    end

    def report
      [:done, yield]
    rescue NotProvable => refusal
      [:refused, refusal.to_h]
    rescue Exception => error
      [:failed, "#{error.class}: #{error.message}"]
    end
    private_class_method :in_child, :report
  end
end
