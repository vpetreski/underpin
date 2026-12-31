# frozen_string_literal: true

# The operator's side of the switch: the commands of monolith/lib/tasks/switch.rake, one after another in one process that
# is already started, so that a command takes as long as the command takes and not as long as Rails needs to start.
# Reads one JSON request on each line, answers with one line that starts with "=> ".
require "rake"
require "stringio"

Rails.application.load_tasks
$stdout.sync = true
puts "=> {}"
while (line = $stdin.gets)
  words, ENV["OPERATOR"], ENV["OPERATOR_PASSWORD"] = JSON.parse(line).values_at("words", "operator", "password")
  task = Rake::Task["switch:#{words.first}"]
  said = StringIO.new
  answer = begin
    real, $stdout, $stderr = [$stdout, $stderr], said, StringIO.new
    task.reenable
    task.invoke(*words.drop(1))
    { routes: said.string.lines.map { |text| JSON.parse(text) } }
  rescue SystemExit => e
    { refused: e.message[/\A\w+/], message: e.message }
  ensure
    $stdout, $stderr = real
  end
  puts "=> #{JSON.generate(answer)}"
end
