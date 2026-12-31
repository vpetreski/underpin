module Underpin
  # What the traced method gets instead of the applicant: `facts.state`, `facts[:state]` or `facts.fetch(:state)`.
  # The same class serves the trace and the replay; only the source of the values differs. It can only be read:
  # anything that would show the applicant as a whole (to_h, is_a?, pattern matching) refuses.
  class Facts < BasicObject
    def initialize(source) = @source = source

    def [](name) = @source.read(name)
    def fetch(name, *) = @source.read(name)

    %i[! == != equal? instance_eval instance_exec].each do |name|
      define_method(name) { |*, &_| @source.refuse("facts can only be read field by field", operation: name) }
    end

    def method_missing(name, *arguments, &block)
      return @source.read(name) if arguments.empty? && !block
      @source.refuse("facts can only be read field by field", operation: name)
    end
  end
end
