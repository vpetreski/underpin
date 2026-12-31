# frozen_string_literal: true

require "digest"
require "json"
require "pg"
require_relative "rules"

# Reads the database after a run and asks whether it is whole. It shares no code with the application: its own SQL, its own
# hash chain, the rules worked out again. It reads as the superuser, whom no wall stops, so nothing can hide from it.
# Each check returns { looked_at:, wrong: }. `PLANTED` damages the database in one way for each check, inside a transaction
# that is undone, and the check has to see it. A check that cannot fail would say nothing.
class DatabaseCheck
  WALLED = "select c.relname from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' where c.relkind = 'r' and c.relnamespace = 'public'::regnamespace order by 1"

  PLANTED = {
    everybody_is_decided: ["delete from decisions where id = (select max(id) from decisions where superseded_at is null)"],
    decisions_are_right: ["update decisions set outcome = case outcome when 'accept' then 'decline' else 'accept' end, field = null where id = (select max(id) from decisions)"],
    quotes_keep_their_answer: ["update quotes set outcome = 'refer', status = 'referred' where id = (select max(id) from quotes where outcome = 'accept')"],
    nobody_is_bound_twice: ["insert into policies select (p).* from (select p #= hstore(array['id', '-1', 'quote_id', (select max(id)::text from quotes where status = 'bindable')]) p from policies p order by id limit 1) one"],
    every_comparison_is_counted: ["update shadow_tallies set requests = requests + 1 where id = (select max(id) from shadow_tallies)"],
    no_row_of_another_agency: ["update applications set tenant_id = (select max(id) from tenants) where id = (select min(id) from applications where tenant_id = (select min(id) from tenants))"],
    audit_chain_is_whole: ["update audit_entries set payload = replace(payload, 'quote', 'qu0te') where id = (select max(id) from audit_entries where payload like '%quote%')"],
    every_entry_is_sealed: ["delete from audit_seals where id = (select max(id) from audit_seals)"]
  }.freeze

  # `asked`: application => agency, `seen`: quote => what the client saw first, `heads`: heads of the audit chain noted on the way
  def initialize(asked: nil, seen: {}, heads: {})
    @asked = asked
    @seen = seen
    @heads = heads
    @connection = connect("postgres", ENV.fetch("POSTGRES_PASSWORD"))
  end

  def all = PLANTED.keys.to_h { |name| [name, send(name)] }

  # => the checks that did not notice the damage made for them
  def blind
    rows("create extension if not exists hstore")
    PLANTED.reject do |name, damage|
      noticed = false
      @connection.transaction do
        rows("set local session_replication_role = replica") # no foreign keys, no triggers
        %w[index_policies_on_tenant_id_and_application_id index_policies_on_tenant_id_and_quote_id].each { |index| rows("drop index #{index}") } if name == :nobody_is_bound_twice
        damage.each { |sql| rows(sql) }
        noticed = send(name)[:wrong].any?
        raise PG::RollbackTransaction
      end
      noticed
    end.keys
  ensure
    rows("drop extension if exists hstore")
  end

  # Everybody whose answers the client was promised, or for whom the audit says that somebody asked, has one valid decision from each carrier.
  def everybody_is_decided
    promised = rows("select tenant_id, subject::bigint application_id, max(version) application_version from
                       (select tenant_id, split_part(payload::jsonb ->> 'subject', '/', 2) subject, (payload::jsonb #>> '{data,version}')::int as version
                        from audit_entries where payload::jsonb ->> 'action' = 'quotes.requested') asked group by 1, 2")
    current = rows("select a.id, a.version, t.slug, count(d.id) decided, count(distinct d.carrier) carriers from applications a join tenants t on t.id = a.tenant_id
                      left join decisions d on d.application_id = a.id and d.application_version = a.version and d.superseded_at is null group by 1, 2, 3").to_h { |row| [row["id"], row] }
    wrong = promised.filter_map do |row|
      found = current[row["application_id"]]
      next "application #{row["application_id"]} is gone" if found.nil?
      next if found["version"] > row["application_version"] # changed since, and nobody has asked again

      "application #{found["id"]} has #{found["decided"]} decisions from #{found["carriers"]} carriers" unless found.values_at("decided", "carriers") == [6, 6]
    end
    lost = @asked.to_h.reject { |id, agency| current.dig(id, "slug") == agency }.map { |id, agency| "application #{id} of #{agency} is not there" }
    result(promised.size, wrong + lost + (@asked && promised.size < @asked.size ? ["the audit knows #{promised.size} of #{@asked.size}"] : []))
  end

  # Nobody's answer changed: each stored decision says what the legacy method, or the approved later rulebook, says about that applicant.
  def decisions_are_right
    looked_at = 0
    wrong = []
    @connection.send_query("select id, carrier, outcome, field, rulebook, applicant from decisions")
    @connection.set_single_row_mode
    @connection.get_result.stream_each do |row|
      looked_at += 1
      stored = row.values_at("outcome", "field")
      right = Rules.answer(row["rulebook"], row["applicant"])
      wrong << "decision #{row["id"]} of #{row["carrier"]}: #{stored.compact.join(" ")}, not #{right.compact.join(" ")}" unless stored == right
    end
    @connection.get_result
    result(looked_at, wrong)
  end

  # What a quote says now, what the audit wrote down when it was issued, what its decision says and what the client saw first.
  def quotes_keep_their_answer
    quotes = rows("select q.id, q.carrier, q.outcome, q.reason, q.rulebook, q.application_version, d.outcome d_outcome, d.reason d_reason, d.rulebook d_rulebook,
                          e.data ->> 'outcome' e_outcome, e.data ->> 'reason' e_reason, e.data ->> 'rulebook' e_rulebook
                     from quotes q
                     left join decisions d on d.application_id = q.application_id and d.application_version = q.application_version and d.carrier = q.carrier and d.superseded_at is null
                     left join (select payload::jsonb ->> 'subject' subject, payload::jsonb -> 'data' as data from audit_entries where payload::jsonb ->> 'action' = 'quote.issued') e
                       on e.subject = 'quote/' || q.id")
    now = quotes.to_h { |quote| [quote["id"], quote] }
    wrong = quotes.filter_map do |quote|
      answers = ["", "d_", "e_"].map { |from| quote.values_at(*%w[outcome reason rulebook].map { |name| from + name }) }
      "quote #{quote["id"]}: now, decision and audit say #{answers.map(&:first)}" unless answers.uniq.size == 1
    end
    wrong += @seen.filter_map { |id, first| "quote #{id} is not what the client saw" unless now[id]&.slice(*first.keys) == first }
    result(quotes.size, wrong)
  end

  def nobody_is_bound_twice
    policies = rows("select p.id, p.application_id, p.quote_id, p.bound_by, q.status quote_status, a.closed_at is not null closed from policies p
                       join quotes q on q.id = p.quote_id join applications a on a.id = p.application_id")
    entries = rows("select payload::jsonb ->> 'act' act, payload::jsonb ->> 'sub' sub from audit_entries where payload::jsonb ->> 'action' = 'policy.bound'")
    twice = %w[application_id quote_id].flat_map { |name| policies.group_by { |policy| policy[name] }.select { |_, some| some.size > 1 }.map { |id, some| "#{some.size} policies for #{name} #{id}" } }
    loose = policies.reject { |policy| policy["quote_status"] == "bound" && policy["closed"] && policy["bound_by"] }.map { |policy| "policy #{policy["id"]} does not fit its quote" }
    bound = rows("select count(*) from quotes where status = 'bound'").first["count"]
    counts = [policies.size, bound, entries.size].uniq.size == 1 ? [] : ["#{policies.size} policies, #{bound} bound quotes, #{entries.size} entries in the audit"]
    agents = entries.reject { |entry| entry["act"].nil? && entry["sub"] }.map { |entry| "a policy bound by #{entry["act"] || "nobody"}" }
    result(policies.size, twice + loose + counts + agents)
  end

  # The counts that move the switch, against the comparisons they were made from. The answers in a row may be fewer, never more: when
  # a silence is counted late, the row starts again.
  def every_comparison_is_counted
    said = rows("select carrier, rulebook, evaluator_source, requests, mismatches, answered_in_a_row from shadow_tallies").to_h { |row| [row.values_at("carrier", "rulebook", "evaluator_source"), row] }
    made = rows("select carrier, rulebook, evaluator_source, count(*) looked_at, count(*) filter (where result <> 'failed') requests, count(*) filter (where result = 'different') mismatches,
                        count(*) filter (where id > silence) in_a_row
                   from (select *, coalesce(max(id) filter (where result = 'failed') over (partition by carrier, rulebook, evaluator_source), 0) silence from comparisons) one group by 1, 2, 3")
           .to_h { |row| [row.values_at("carrier", "rulebook", "evaluator_source"), row] }
    wrong = (said.keys | made.keys).filter_map do |key|
      counted, found = said[key], made[key]
      next if counted && found && counted.values_at("requests", "mismatches") == found.values_at("requests", "mismatches") && counted["answered_in_a_row"] <= found["in_a_row"]

      "#{key.first}: counted #{counted&.values_at("requests", "mismatches", "answered_in_a_row").inspect}, compared #{found&.values_at("requests", "mismatches", "in_a_row").inspect}"
    end
    result(made.values.sum { |row| row["looked_at"] }, wrong)
  end

  # Every client writes the name of its agency into the business name. A row that points to a row of another agency, a business under
  # the wrong agency, or a row that the application's own role can see without being that agency is wrong.
  def no_row_of_another_agency
    tables = rows(WALLED).map { |row| row["relname"] }
    looked_at = tables.sum { |table| rows("select count(*) from #{table}").first["count"] }
    wrong = rows("select a.id, t.slug from applications a join tenants t on t.id = a.tenant_id where a.business_name not like t.slug || ' %'").map { |row| "application #{row["id"]} stands under #{row["slug"]}" }
    links = rows("select r.conrelid::regclass::text child, r.confrelid::regclass::text parent, (select attname from pg_attribute where attrelid = r.conrelid and attnum = r.conkey[2]) as column
                    from pg_constraint r where r.contype = 'f' and cardinality(r.conkey) = 2")
    wrong += links.filter_map do |link|
      crossed = rows("select count(*) from #{link["child"]} c join #{link["parent"]} p on p.id = c.#{link["column"]} where p.tenant_id <> c.tenant_id").first["count"]
      "#{crossed} rows of #{link["child"]} point to #{link["parent"]} of another agency" if crossed.positive?
    end
    result(looked_at, wrong + seen_through_the_wall(tables))
  end

  def audit_chain_is_whole
    entries = rows("select s.seq, e.payload, s.previous, s.digest, t.slug from audit_seals s join tenants t on t.id = s.tenant_id left join audit_entries e on e.id = s.entry_id order by s.tenant_id, s.seq")
    wrong = entries.group_by { |entry| entry["slug"] }.flat_map do |agency, chain|
      head = "0" * 64
      broken = chain.each_with_index.find do |entry, index|
        whole = entry["seq"] == index + 1 && entry["previous"] == head && entry["digest"] == Digest::SHA256.hexdigest("#{head}\n#{entry["payload"]}")
        head = entry["digest"]
        !whole
      end
      cut = @heads.fetch(agency, []).reject { |noted| chain.dig(noted["seq"] - 1, "digest") == noted["digest"] }
      [broken && "#{agency}: broken at entry #{broken.first["seq"]}", *cut.map { |noted| "#{agency}: the head noted at #{noted["seq"]} is gone" }].compact
    end
    result(entries.size, wrong)
  end

  # The entries themselves are asked, not the job's list of work.
  def every_entry_is_sealed
    open = rows("select t.slug, count(*) from audit_entries e join tenants t on t.id = e.tenant_id where not exists (select from audit_seals where entry_id = e.id) group by 1")
    result(rows("select count(*) from audit_entries").first["count"], open.map { |row| "#{row["count"]} entries of #{row["slug"]} have no seal" })
  end

  def heads = rows("select distinct on (s.tenant_id) t.slug, s.seq, s.digest from audit_seals s join tenants t on t.id = s.tenant_id order by s.tenant_id, s.seq desc").to_h { |row| [row["slug"], row.slice("seq", "digest")] }

  def rows(sql, values = []) = @connection.exec_params(sql, values).to_a

  private

  def result(looked_at, wrong) = { looked_at:, wrong: }

  # The application's own role: without an agency it sees nothing, with one it sees that agency.
  def seen_through_the_wall(tables)
    app = connect("underpin_app", ENV.fetch("DATABASE_PASSWORD"))
    agencies = rows("select id, slug from tenants")
    tables.flat_map do |table|
      free = app.exec("select count(*) from #{table}").first["count"]
      others = agencies.sum do |agency|
        app.transaction do
          app.exec_params("select set_config('app.tenant', $1, true)", [agency["id"].to_s])
          app.exec_params("select count(*) from #{table} where tenant_id <> $1", [agency["id"]]).first["count"]
        end
      end
      free + others == 0 ? [] : ["#{table} shows #{free} rows to nobody and #{others} to a stranger"]
    end
  ensure
    app&.close
  end

  def connect(user, password)
    PG.connect(host: ENV.fetch("DATABASE_HOST"), dbname: "underpin", user:, password:).tap { |connection| connection.type_map_for_results = PG::BasicTypeMapForResults.new(connection) }
  end
end
