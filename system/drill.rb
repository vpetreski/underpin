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
    @journeys.log.tell { |text| say(text) }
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
  rescue StandardError => e
    broken_off(e)
  end

  private

  def say(text) = puts("[#{format("%4d", Load.now - @started)} s] #{text}")
  def detail(lines) = Array(lines).each { |line| puts "         #{line}" }

  def empty!
    used = @routes.all.any? || @routes.evidence.values.any? { |seen| seen.requests.positive? || seen.answered_in_a_row.positive? }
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
    detail(spans(step).map { |span, times| "#{span.to_s.ljust(7)} #{Log.words(times)}" })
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
      return evidence.tap { say "enough for every carrier after #{(Load.now - started).round} s"; detail(@routes.table) } if yield(evidence)
      raise "not enough after #{limit} s: #{evidence.map { |carrier, seen| "#{carrier} #{seen}" }.join("; ")}" if Load.now - started > limit

      if Load.now - shown > 30
        shown = Load.now
        say "watching: the slowest carrier has #{evidence.values.map(&:requests).min} answers, #{evidence.values.map(&:answered_in_a_row).min} in a row; #{evidence.values.sum(&:mismatches)} differ in all"
      end
      sleep 1
    end
  end

  def faults
    @silences_before = silences(@started)
    fault("the appetite service is killed", "kill appetite", "start appetite")
    fault("a service that needs two seconds", "replace slow", "restore slow")
    fault("another evaluator, wrong at every limit", "replace other", "restore other") do
      refused!("a new rulebook while an unproved evaluator runs", "proof_missing", @lever.rulebook("harbor", "velloway", Rules::FIRST, Rules::SECOND))
    end
  end

  def fault(name, breaking, mending)
    from = Load.now
    step(name) do
      host(breaking)
      sleep FAULT
      yield if block_given?
      host(mending)
      @healthy = Load.now
      { different_answers: differences(from), silences: silences(from) }
    end
  end

  # Each request that the service did not answer: how often, why, and how long the caller waited.
  def silences(from, to = Load.now)
    @database.rows("select failure, count(*), min(took_ms), percentile_disc(0.5) within group (order by took_ms) half, max(took_ms) from comparisons
                    where result = 'failed' and created_at between to_timestamp($1) and to_timestamp($2) group by 1 order by 2 desc", [from, to])
             .to_h { |row| [row["failure"], { times: row["count"], shortest_ms: row["min"], half_within_ms: row["half"], longest_ms: row["max"] }] }
  end

  # The same clock for the requests that were answered, to compare with.
  def answers_took
    @database.rows("select count(*) times, percentile_disc(array[0.5, 0.95, 0.99, 1]) within group (order by took_ms) ms from comparisons where result <> 'failed'")
             .first.then { |row| { times: row["times"], half_95_99_all_within_ms: row["ms"] } }
  end

  # From the comparisons themselves: the counts follow a moment later.
  def differences(from) = @database.rows("select carrier, count(*) from comparisons where result = 'different' and created_at >= to_timestamp($1) group by 1", [from]).to_h { |row| row.values_at("carrier", "count") }

  # Everything without a quote is decided again by the legacy code. The clock runs from the command to the last of them.
  def step_back
    step("one step back, all twelve routes, applications under way") do
      open = @load.open
      command = Load.now
      moved!(@routes.move(:back, "service"))
      moved = Load.now - command
      locked_by_silence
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

  # Right after the faults the lever is locked for each carrier that was asked and got no answer. The service is healthy again,
  # but nobody can unlock the lever. A thousand answers in a row do.
  def locked_by_silence
    silent = @routes.evidence.reject { |_, seen| seen.answers? }.keys
    raise "no carrier was locked by the faults" if silent.empty?

    silent.each { |carrier| refused!("#{carrier} forward again, soon after its silences", "too_silent", @lever.forward("harbor", carrier, "canary")) }
    @unlocked = { carriers: silent }
  end

  def forward_again
    say "what the traffic says after the faults:"
    detail(@routes.table)
    watch(limit: 900) { |evidence| evidence.values.all?(&:holds?) }
    @unlocked.merge!(seconds_after_the_last_fault: (Load.now - @healthy).round, silences_meanwhile: silences(@healthy))
    detail("silences since the last fault: #{@unlocked[:silences_meanwhile]}")
    step("forward again, all twelve routes") { moved!(@routes.move(:forward, "canary")) }
  end

  # v02 asks an applicant with a split old class code which class it is. That changes answers, so a person has to agree.
  def mend_a_rule
    change = ->(agency, carrier) { @lever.rulebook(agency, carrier, Rules::FIRST, Rules::SECOND) }
    Lever::AGENCIES.each { |agency| refused!("new rules in #{agency} before anybody has approved them", "changes_not_approved", change.(agency, Lever::CARRIERS.first)) }
    @journeys.rulebooks = [Rules::FIRST, Rules::SECOND]
    step("the mended rule, approved by a person, all twelve routes") do
      Lever::AGENCIES.each { |agency| @journeys.person(agency, "rules_approver").sign_in.approve(Rules::SECOND) }
      moved!(@routes.every.to_h { |agency, carrier| [[agency, carrier], change.(agency, carrier)] })
    end
    sleep FAULT
  end

  def finish
    @load.finish
    @journeys.close
    @journeys.log.hush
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
      comparisons: "select count(*) from decisions where comparison = 'waiting'", counts: "select count(*) from comparisons where counted_at is null",
      seals: "select count(*) from audit_entries e where not exists (select from audit_seals where entry_id = e.id)", policies: "select count(*) from policies where status = 'bound'" }
      .transform_values { |sql| @database.rows(sql).first["count"] }
  end

  def write(seconds, found, blind)
    log = @journeys.log
    counts = @journeys.counts
    whole = ->(*names) { names.all? { |name| found[name][:wrong].empty? } && (blind & names).empty? }
    failed = log.failures.size
    results = {
      shadow_bound: { pass: @shadow.values.all?(&:holds?), carriers: @shadow.transform_values(&:facts) },
      switch_locked_without_proof: { pass: @refusals.all? { |refusal| refusal[:pass] }, refused: @refusals },
      step_back: { pass: @again[:left].zero? && whole.(:quotes_keep_their_answer), routes: 12, seconds_for_the_command: @again[:seconds_for_the_command], quotes_kept: found[:quotes_keep_their_answer][:looked_at] },
      inflight_after_step_back: { pass: @again[:left].zero? && @again[:by_the_first_rules] == @again[:decisions] && @again[:changed].zero? && whole.(:everybody_is_decided), **@again },
      bind_refused_for_agent: { pass: counts[:agents_tried].positive? && counts[:agents_tried] == counts[:agents_refused] && whole.(:nobody_is_bound_twice), tried: counts[:agents_tried], refused: counts[:agents_refused] },
      tenant_isolation: { pass: counts[:strangers_refused].positive? && log.failures.none? { |request| request.kind == :other_agency } && whole.(:no_row_of_another_agency), asked_for_another_agency: counts[:strangers_refused], rows: found[:no_row_of_another_agency][:looked_at] },
      audit_chain: { pass: whole.(:audit_chain_is_whole, :every_entry_is_sealed), entries: found[:audit_chain_is_whole][:looked_at] }
    }
    pass = failed.zero? && blind.empty? && @drained && found.values.all? { |one| one[:wrong].empty? } && results.values.all? { |one| one[:pass] }
    results[:drill] = { pass:, **whole_run(seconds), policies: found[:nobody_is_bound_twice][:looked_at], locked_until_answers_came: @unlocked }
    details = { **run_in_detail, database: found.transform_values { |one| { **one, wrong: one[:wrong].first(20) } },
                blind:, drained: @drained, silences_before_the_faults: @silences_before, silences_after_the_faults: silences(@healthy), answers_took: answers_took }
    save(results, details)
    close(pass)
  end

  # A step that was not made ends the drill. What everybody got until then is counted all the same.
  def broken_off(error)
    say "BROKEN OFF: #{error.full_message(highlight: false)}"
    begin
      @load.finish
    rescue StandardError => e
      say e.message
    end
    @journeys.log.hush
    save({ drill: { pass: false, broken_off: error.message, **whole_run(Load.now - @started) } }, run_in_detail)
    close(false)
  end

  # Every request of the run, whenever it was sent, also between the steps.
  def whole_run(seconds)
    all = Log.summary(@journeys.log.all)
    { **all.slice(:requests, :failed), seconds: seconds.round, new_businesses_a_second: RATE, answers_compared: @journeys.counts[:answers], **all.slice(:p50_ms, :p95_ms, :p99_ms, :max_ms) }
  end

  def run_in_detail
    { steps: @steps.map { |one| { name: one.name, at_second: (one.from - @started).round, seconds: (one.to - one.from).round(2), **one.facts, **spans(one) } },
      kinds: @journeys.log.all.group_by(&:kind).transform_values { |some| Log.summary(some) }, failures:, counts: @journeys.counts }
  end

  def failures = @journeys.log.failures.group_by { |request| [request.kind, request.failure] }.map { |(kind, failure), some| { kind:, failure:, times: some.size, first_at_second: (some.first.due - @started).round } }

  def save(results, details)
    FileUtils.mkdir_p("/tmp/out")
    File.write("/tmp/out/results.json", JSON.generate(results))
    File.write("/tmp/out/drill.json", "#{JSON.pretty_generate(details)}\n")
  end

  def close(pass)
    log = @journeys.log
    counts = @journeys.counts
    failures.each { |failure| say "FAILED #{failure[:times]} times: #{failure[:kind]}, #{failure[:failure]}, first at second #{failure[:first_at_second]}" }
    say "the whole run: #{Log.words(Log.summary(log.all)).lstrip}"
    say "#{counts[:answers]} answers compared with the rules, #{counts[:answers_changed_on_purpose]} changed by the approved rule"
    say(pass ? "the drill passed" : "THE DRILL FAILED")
    exit(pass ? 0 : 1)
  end
end

Drill.new.call if $PROGRAM_NAME == __FILE__
