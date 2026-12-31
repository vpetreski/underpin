# frozen_string_literal: true

module Agents
  # What to ask the person when a carrier cannot decide without an answer. One question for each field that may be missing.
  QUESTIONS = {
    class_code: "What does the business do, day to day? The answer is its NAICS code with the edition, such as 2022-722511. Use unknown only if the person cannot tell.",
    revenue: "What does the business take in over a year, in whole dollars?",
    payroll: "What does it pay its people over a year, in whole dollars?",
    employees: "How many people work there?",
    power_units: "How many vehicles with an engine does the business use?",
    founded_on: "On which day was the business founded?",
    owned_since: "Since which day has it had its present owner?",
    owner_trade_years: "For how many years has the owner worked in this trade, here or elsewhere?",
    loss_count_3y: "How many losses were there in the last three years? None is 0, and only the person can say so.",
    loss_total_3y: "What did the losses of the last three years come to, in whole dollars?",
    building_cover: "Is the building to be insured as well?",
    sprinklered: "Does the building have sprinklers?",
    has_prior_wc: "Has the business had workers' compensation cover until now?",
    year_built: "In which year was the building put up?",
    systems_updated_on: "On which day were wiring, plumbing, heating and roof last renewed?",
    coast_feet: "How far is the building from the coast, in feet?",
    online_pct: "How much of the sales is made online, in percent?",
    liquor_pct: "How much of the sales is alcohol, in percent?"
  }.freeze
end
