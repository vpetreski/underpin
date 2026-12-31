# frozen_string_literal: true

require "fileutils"
require "time"
require_relative "journeys"
require_relative "routes"

$stdout.sync = true

# The whole move, on the running system, while two agencies work. Started by ../underpin drill inside the container `tools`.
# What only the host can do, such as killing a container, is asked for with a line that starts with "@ "; the host answers
# with a line when it is done.
class Drill
  RATE = Float(ENV.fetch("RATE", "20"))
  # Seconds before and after each step whose times are compared with those during it.
  BESIDE = 10
  # A move takes a moment. Its times are taken over at least so many seconds.
  DURING = 5
  FAULT = 25

  Step = Struct.new(:name, :from, :to, :facts)

  def initialize
    @database = DatabaseCheck.new
    @routes = Routes.new(@database)
    @lever = @routes.lever
    @load = Load.new
    @journeys = Journeys.new(@load)
    @steps = []
    @refusals = []
    @heads = Hash.new { |all, agency| all[agency] = [] }
    @findings = []
    @started = Load.now
  end

  def call
    empty!
    @load.start(RATE) { |number, due| @journeys.begin(number, due) }
    say "#{RATE.round} new businesses a second in two agencies, all decided by the legacy code"
    sleep BESIDE * 2

    climb
    faults
    step_back
    forward_again
    mend_a_rule
    sleep BESIDE
    finish
  end

  private

  def say(text) = puts("[#{format("%4d", Load.now - @started)} s] #{text}")
  def detail(lines) = Array(lines).each { |line| puts "         #{line}" }

  def empty!
    used = @routes.all.any? || @routes.evidence.values.any? { |seen| seen.requests.positive? }
    abort "This database has already seen a move. The drill needs an empty one." if used
  end

  # One step, with the times of everybody's requests before, during and after it.
  def step(name)
    from = Load.now
    facts = yield || {}
    to = Load.now
    @steps << Step.new(name, from, to, facts)
    note_heads
    sleep [DURING - (to - from), 0].max + BESIDE
    show(@steps.last)
  end

  def show(step)
    say "#{step.name}: #{(step.to - step.from).round(2)} s"
    detail(spans(step).map { |span, times| "#{span.to_s.ljust(7)} #{times[:requests].to_s.rjust(5)} requests, #{times[:failed]} failed, half within #{times[:p50_ms]} ms, 95 % within #{times[:p95_ms]}, 99 % within #{times[:p99_ms]}, slowest #{times[:max_ms]}" })
  end

  def spans(step)
    ends = [step.to, step.from + DURING].max
    { before: [step.from - BESIDE, step.from], during: [step.from, ends], after: [ends, ends + BESIDE] }.transform_values { |from, to| @journeys.log.between(from, to) }
  end

  # The heads of the audit chains, noted outside the database: only so can a cut-off end be seen later.
  def note_heads = @database.heads.each { |agency, head| @heads[agency] << head }

  def host(words)
    puts "@ #{words}"
    raise "the host did not do it: #{words}" unless $stdin.gets.to_s.strip == "done"
  end

  # The lever has to refuse, and for this reason.
  def refused!(what, reason, answer)
    pass = answer[:refused] == reason
    @refusals << { what:, reason: answer[:refused], pass: }
    say "#{pass ? "refused, as it should be" : "NOT REFUSED"}: #{what}. #{answer[:message]}"
  end

  def moved!(answers)
    no = answers.select { |_, answer| answer[:refused] }
    raise "did not move: #{no.map { |route, answer| "#{route.join("/")}: #{answer[:message]}" }.join("; ")}" if no.any?

    { routes: answers.size }
  end

  def climb
    step("legacy to shadow, all twelve routes") { moved!(@routes.move(:forward, "legacy")) }
    refused!("canary without enough traffic", "bound_too_high", @lever.forward("harbor", "larkmoor", "shadow"))
    @shadow = watch { |evidence| evidence.values.all?(&:holds?) }
    step("shadow to canary") { moved!(@routes.move(:forward, "shadow")) }
    step("canary to service") { moved!(@routes.move(:forward, "canary")) }
  end

  # Waits while real requests are compared. => the evidence at the end
  def watch(limit: 1_500)
    started = shown = Load.now
    loop do
      evidence = @routes.evidence
      return evidence.tap { say "the bound holds after #{(Load.now - started).round} s"; detail(@routes.table) } if yield(evidence)
      raise "the bound does not hold after #{limit} s: #{evidence.map { |carrier, seen| "#{carrier} #{seen}" }.join("; ")}" if Load.now - started > limit

      if Load.now - shown > 30
        shown = Load.now
        say "watching: #{evidence.values.map(&:requests).min} of 4741 requests compared for the slowest carrier, #{evidence.values.sum(&:mismatches)} differ"
      end
      sleep 1
    end
  end

  def faults
    fault("the appetite service is killed", "kill appetite", "start appetite")
    fault("a service that needs two seconds", "replace slow", "restore slow")
    fault("another evaluator, wrong at every limit", "replace other", "restore other") do
      refused!("a new rulebook while an unproved evaluator runs", "proof_missing", @lever.rulebook("harbor", "velloway", Rules::FIRST, Rules::SECOND))
    end
  end

  def fault(name, breaking, mending)
    before = @routes.evidence
    step(name) do
      host(breaking)
      sleep FAULT
      yield if block_given?
      host(mending)
      { mismatches_counted: difference(before, @routes.evidence) }
    end
  end

  def difference(before, after) = after.to_h { |carrier, seen| [carrier, seen.mismatches - before[carrier].mismatches] }.reject { |_, number| number.zero? }

  # Everything without a quote is decided again by the legacy code. The clock runs from the command to the last of them.
  def step_back
    step("one step back, all twelve routes, applications under way") do
      open = @load.open
      command = Load.now
      moved!(@routes.move(:back, "service"))
      moved = Load.now - command
      sleep 0.2 until undecided.zero? || Load.now - command > 600
      @again = decided_again(command).merge(seconds_for_the_command: moved.round(2), steps_open_at_the_client: open, left: undecided)
    end
    detail "#{@again[:decisions]} decisions of #{@again[:applications]} applications made again, the last one #{@again[:seconds_to_the_last]} s after the command; #{@again[:left]} left"
  end

  RETIRED = "from decisions old join applications a on a.id = old.application_id and a.version = old.application_version
             left join decisions newer on newer.application_id = old.application_id and newer.application_version = old.application_version and newer.carrier = old.carrier and newer.superseded_at is null
             where old.superseded_by = 'step_back'"

  def undecided = @database.rows("select count(*) #{RETIRED} and newer.id is null").first["count"]

  def decided_again(command)
    row = @database.rows("select count(*) decisions, count(distinct old.application_id) applications, count(*) filter (where newer.rulebook = $1) by_the_first_rules,
                                 count(*) filter (where (newer.outcome, newer.field) is distinct from (old.outcome, old.field)) changed,
                                 extract(epoch from max(newer.created_at))::float8 last #{RETIRED} and newer.id is not null", [Rules::FIRST]).first
    { **row.slice("decisions", "applications", "by_the_first_rules", "changed").transform_keys(&:to_sym), seconds_to_the_last: (row["last"] - command).round(2) }
  end

  # A carrier whose failures were counted during the faults stays locked. One with a stray failure may need more traffic
  # first; if fifteen minutes are not enough, it stays locked too, and the results name it.
  def forward_again
    say "forward again; what the traffic says now:"
    detail(@routes.table)
    @locked, open = @routes.evidence.partition { |_, seen| seen.mismatches > 3 }.map { |some| some.map(&:first) }
    @locked.each { |carrier| refused!("#{carrier} to the service, after its failures", "bound_too_high", @lever.forward("harbor", carrier, "canary")) }
    raise "no carrier can go forward again" if open.empty?

    waited = Load.now
    sleep 5 until (still = @routes.evidence.slice(*open).reject { |_, seen| seen.holds? }.keys).empty? || Load.now - waited > 900
    still.each { |carrier| say "#{carrier} stays locked: #{@routes.evidence[carrier].requests} compared, #{@routes.evidence[carrier].mismatches} differ or failed" }
    @locked += still
    @open = open -= still
    raise "no carrier can go forward again" if open.empty?

    step("forward again, #{open.size} carriers") { moved!(@routes.move(:forward, "canary", routes: @routes.every(open))) }
  end

  # v02 asks an applicant with a split old class code which class it is. That changes answers, so a person has to agree.
  def mend_a_rule
    change = ->(agency, carrier) { @lever.rulebook(agency, carrier, Rules::FIRST, Rules::SECOND) }
    Lever::AGENCIES.each { |agency| refused!("new rules in #{agency} before anybody has approved them", "changes_not_approved", change.(agency, @open.first)) }
    @journeys.rulebooks = [Rules::FIRST, Rules::SECOND]
    step("the mended rule, approved by a person, for #{@open.size} carriers") do
      Lever::AGENCIES.each { |agency| @journeys.person(agency, "rules_approver").sign_in.approve(Rules::SECOND) }
      moved!(@routes.every(@open).to_h { |agency, carrier| [[agency, carrier], change.(agency, carrier)] })
    end
    sleep FAULT
  end

  def finish
    @load.finish
    @journeys.close
    measured = Load.now - @started
    say "no more traffic; the jobs finish what they have"
    @drained = drained?
    @lever.close
    check = DatabaseCheck.new(asked: @journeys.asked, seen: @journeys.seen, heads: @heads)
    found = check.all
    blind = check.blind
    found.each { |name, one| say "#{one[:wrong].empty? ? "ok   " : "WRONG"} #{name.to_s.tr("_", " ")}, #{one[:looked_at]} looked at"; detail(one[:wrong].first(5)) }
    say(blind.empty? ? "each of these checks also saw the damage that was made for it, and undone" : "BLIND: #{blind.join(", ")}")
    write(measured, found, blind)
  end

  def drained?
    limit = Load.now + 180
    sleep 1 until (left = waiting).values.all?(&:zero?) || Load.now > limit
    detail("still waiting: #{left}") if left.values.any?(&:positive?)
    left.values.all?(&:zero?)
  end

  def waiting
    { events: "select count(*) from outbox_events where published_at is null", prices: "select count(*) from quote_requests where status = 'waiting'",
      comparisons: "select count(*) from decisions where comparison = 'waiting'", policies: "select count(*) from policies where status = 'bound'" }
      .transform_values { |sql| @database.rows(sql).first["count"] }
  end

  def write(seconds, found, blind)
    log = @journeys.log
    counts = @journeys.counts
    whole = ->(*names) { names.all? { |name| found[name][:wrong].empty? } && (blind & names).empty? }
    failures = log.failures.group_by { |request| [request.kind, request.failure] }.map { |(kind, failure), some| { kind:, failure:, times: some.size, first_at_second: (some.first.due - @started).round } }
    failed = log.failures.size
    results = {
      shadow_bound: { pass: @shadow.values.all?(&:holds?), carriers: @shadow.transform_values { |seen| { requests: seen.requests, mismatches: seen.mismatches, at_most: seen.bound.round(6) } } },
      switch_locked_without_proof: { pass: @refusals.all? { |refusal| refusal[:pass] }, refused: @refusals },
      step_back: { pass: @again[:left].zero? && whole.(:quotes_keep_their_answer), routes: 12, seconds_for_the_command: @again[:seconds_for_the_command], quotes_kept: found[:quotes_keep_their_answer][:looked_at] },
      inflight_after_step_back: { pass: @again[:left].zero? && @again[:by_the_first_rules] == @again[:decisions] && @again[:changed].zero? && whole.(:everybody_is_decided), **@again },
      bind_refused_for_agent: { pass: counts[:agents_tried].positive? && counts[:agents_tried] == counts[:agents_refused] && whole.(:nobody_is_bound_twice), tried: counts[:agents_tried], refused: counts[:agents_refused] },
      tenant_isolation: { pass: counts[:strangers_refused].positive? && log.failures.none? { |request| request.kind == :other_agency } && whole.(:no_row_of_another_agency), asked_for_another_agency: counts[:strangers_refused], rows: found[:no_row_of_another_agency][:looked_at] },
      audit_chain: { pass: whole.(:audit_chain_is_whole), entries: found[:audit_chain_is_whole][:looked_at] }
    }
    pass = failed.zero? && blind.empty? && @drained && found.values.all? { |one| one[:wrong].empty? } && results.values.all? { |one| one[:pass] }
    results[:drill] = { pass:, requests: log.all.size, failed:, seconds: seconds.round, new_businesses_a_second: RATE, answers_compared: counts[:answers],
                        policies: found[:nobody_is_bound_twice][:looked_at], locked_after_the_faults: @locked, **Log.summary(log.all).slice(:p50_ms, :p95_ms, :p99_ms, :max_ms) }
    details = { steps: @steps.map { |one| { name: one.name, at_second: (one.from - @started).round, seconds: (one.to - one.from).round(2), **one.facts, **spans(one) } },
                kinds: log.all.group_by(&:kind).transform_values { |some| Log.summary(some) }, failures:, counts:, database: found.transform_values { |one| { **one, wrong: one[:wrong].first(20) } },
                blind:, drained: @drained }
    FileUtils.mkdir_p("/tmp/out")
    File.write("/tmp/out/results.json", JSON.generate(results))
    File.write("/tmp/out/drill.json", "#{JSON.pretty_generate(details)}\n")
    failures.each { |failure| say "FAILED #{failure[:times]} times: #{failure[:kind]}, #{failure[:failure]}, first at second #{failure[:first_at_second]}" }
    say "#{log.all.size} requests, #{failed} failed; #{counts[:answers]} answers compared with the rules, #{counts[:answers_changed_on_purpose]} changed by the approved rule"
    say(pass ? "the drill passed" : "THE DRILL FAILED")
    exit(pass ? 0 : 1)
  end
end

Drill.new.call if $PROGRAM_NAME == __FILE__
