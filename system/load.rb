# frozen_string_literal: true

# An open loop: each request has a moment at which it is due, fixed before anybody knows how the server is doing. A slow
# server therefore gets no pause, and the time it takes is counted from the moment the request was due, not from the
# moment a free thread sent it. A closed loop, where the next request waits for the last answer, hides exactly the bad seconds.
class Load
  WORKERS = 96

  attr_reader :error

  def self.now = Process.clock_gettime(Process::CLOCK_REALTIME)

  def initialize(workers: WORKERS)
    @later = [] # [due, work], the earliest first
    @lock = Mutex.new
    @changed = ConditionVariable.new
    @ready = Queue.new
    @open = 0
    @threads = [Thread.new { hand_out }, *Array.new(workers) { Thread.new { work } }]
  end

  # `rate` new journeys a second, evenly, from now on. The block gets the number of the journey and its moment.
  def start(rate, &journey)
    @arrivals = Thread.new do
      first = Load.now
      (0..).each do |number|
        due = first + number.fdiv(rate)
        pause = due - Load.now
        sleep(pause) if pause.positive?
        break if @stopping

        at(due) { journey.call(number, due) }
      end
    end
  end

  # Does the work at that moment. A journey uses this for its next step.
  def at(due, &work)
    @lock.synchronize do
      @open += 1
      @later.insert(@later.bsearch_index { |other, _| other > due } || @later.size, [due, work])
      @changed.signal
    end
  end

  def open = @lock.synchronize { @open }

  # No new journeys; those under way go on to their end.
  def finish(within: 120)
    @stopping = true
    @arrivals&.join
    limit = Load.now + within
    sleep 0.1 while open.positive? && Load.now < limit
    raise "#{open} steps did not end in #{within} s" if open.positive?

    @threads.each(&:kill)
    raise error if error
  end

  private

  def hand_out
    loop do
      @lock.synchronize do
        pause = @later.empty? ? nil : @later.first.first - Load.now
        next @ready << @later.shift.last if pause && pause <= 0

        @changed.wait(@lock, pause)
      end
    end
  end

  def work
    while (step = @ready.pop)
      begin
        step.call
      rescue StandardError => e
        @error ||= e # a mistake in this program, not in the server
      ensure
        @lock.synchronize { @open -= 1 }
      end
    end
  end
end
