module Underpin
  # Everything a method could read besides the facts. During a trace each of these refuses; outside of one they
  # work as before, because the prover itself still reads source files.
  module HiddenInputs
    # Looking at the text of a path reads nothing.
    PATH_ARITHMETIC = %i[join basename dirname extname split fnmatch fnmatch? path absolute_path?].freeze
    KERNEL = %i[rand srand gets readline readlines open ` system spawn exec fork select test syscall load].freeze
    IO_READS = %i[read gets getc getbyte readline readlines readchar readbyte readpartial read_nonblock sysread pread
                  each each_line each_byte each_char eof? stat].freeze
    SOCKETS = %w[BasicSocket Socket TCPSocket TCPServer UDPSocket UNIXSocket UNIXServer Addrinfo].freeze
    # Drivers and caches written in C or behind a pool. They are guarded when the application has loaded them.
    STORES = %w[PG::Connection SQLite3::Database SQLite3::Statement Mysql2::Client Trilogy ActiveSupport::Cache::Store
                ActiveRecord::ConnectionAdapters::AbstractAdapter ActiveRecord::ConnectionAdapters::ConnectionPool].freeze

    module_function

    def guard
      # Loaded first, or a method that loads them later would get them unguarded.
      %w[date socket securerandom].each { |library| require library }
      guard_clock
      guard_random
      guard_system
      guard_named(SOCKETS, "network", :singleton)
      guard_named(STORES, "database or cache", :instance)
    end

    def guard_clock
      refuse(Time.singleton_class, %i[now], "clock")
      # Time.new(2027, 1, 1) is a plain value; only without a date it is the clock.
      refuse(Time.singleton_class, %i[new], "clock") { |arguments| arguments.empty? }
      refuse(Date.singleton_class, %i[today], "clock")
      refuse(DateTime.singleton_class, %i[now], "clock")
      refuse(Process.singleton_class, Process.singleton_methods(false), "clock or process")
    end

    def guard_random
      refuse(Random.singleton_class, [:new, *Random.singleton_methods(false)], "random")
      refuse(Random, Random.instance_methods(false), "random")
      refuse(SecureRandom.singleton_class, SecureRandom.singleton_methods, "random")
      refuse(Array, %i[shuffle shuffle! sample], "random")
    end

    def guard_system
      refuse(ENV.singleton_class, ENV.singleton_methods(false), "environment")
      refuse(Kernel, KERNEL, "random, file or process", private: true)
      refuse(Kernel.singleton_class, KERNEL, "random, file or process")
      refuse(File.singleton_class, [:new, *(File.singleton_methods(false) | IO.singleton_methods(false))] - PATH_ARITHMETIC, "file")
      refuse(IO.singleton_class, [:new, *IO.singleton_methods(false)], "file")
      refuse(IO, IO_READS, "file")
      refuse(File::Stat.singleton_class, %i[new], "file")
      refuse(FileTest.singleton_class, FileTest.singleton_methods(false), "file")
      refuse(Dir.singleton_class, [:new, *Dir.singleton_methods(false)], "file")
      # Another thread would run outside of the trace.
      refuse(Thread.singleton_class, %i[new start fork], "thread")
      refuse(Ractor.singleton_class, %i[new], "thread")
    end

    def guard_named(names, kind, side)
      names.each do |name|
        next unless Object.const_defined?(name)
        owner = Object.const_get(name)
        refuse(owner.singleton_class, [:new, *owner.singleton_methods(false)], kind)
        refuse(owner, owner.public_instance_methods(false), kind) if side == :instance
      end
    end

    def refuse(owner, names, kind, private: false, &only_if)
      # to_s and not inspect: ENV.inspect would print every secret of the environment into the refusal.
      label = owner.singleton_class? ? "#{owner.attached_object}." : "#{owner}#"
      guard = Module.new do
        names.uniq.each do |name|
          define_method(name) do |*arguments, **options, &block|
            run = Execution.current
            if run && (only_if.nil? || only_if.call(arguments))
              run.refuse("a hidden input (#{kind}): the answer may depend on more than the facts", operation: "#{label}#{name}")
            end
            super(*arguments, **options, &block)
          end
          private(name) if private
        end
      end
      owner.prepend(guard)
    end
  end
end
