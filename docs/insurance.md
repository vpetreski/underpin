# The insurance in this repository

For an engineer who has never worked in insurance. **The six carriers and all their rules are invented.** No real carrier or platform was a model for them. The class codes, the state laws and the federal notices are real,
with a source for each, except one that we name (Ohio). This is not legal advice.

## What happens before a policy exists

A small business wants insurance. An insurance agency fills in one **application** and sends it to several **carriers** (insurance companies).

1. **Appetite**: does this carrier want this kind of business at all? This is the decision that moves in this repository.
2. **Quote**: a price for a precise cover, valid for a limited time.
3. **Bind**: a licensed person at the agency accepts for the client. The carrier is now on the risk. A **binder** is "a temporary insurance contract delivered by the insurer to the insured" until the policy is there [1].
4. **Issue**: the policy itself.

Four products (**lines**) are sold here:

| Code | Line | Covers |
|---|---|---|
| `bop` | business owner's policy | the building, its contents and liability in one package for small firms |
| `gl` | general liability | injury and damage to other people |
| `wc` | workers' compensation | employees hurt at work |
| `auto` | commercial auto | the vehicles of the business |

An **admitted** carrier is licensed by the state. A **surplus lines** carrier is not, and may only take what the admitted market did not want. Pennsylvania, for example, asks for a documented "declination of coverage from at
least three admitted insurers" [2]. So a decline has a use of its own, and "we do not sell that here" is a different answer from "no".

## The five answers

| Answer | Meaning |
|---|---|
| `accept` | the carrier wants it |
| `refer` | wanted, but a person at the carrier has to look first |
| `decline` | the carrier sells this cover and does not want this business |
| `not_offered` | the carrier does not sell this line, or not in this state. Nothing was said about the business |
| `needs_answer` | one question is open. The answer names the field |

**Order.** Inside every carrier: `not_offered`, then `needs_answer`, then `decline`, then `refer`, then `accept`. The first that fits is the answer. So an open question comes before a decline, even when the carrier would decline
anyway. A question is asked only where it matters: nobody asks a tenant about the roof.

A missing answer is normal at this stage and is never the same as zero. "Founded this year" is 0 years. "Did not say" is nothing.

## The six carriers

| Carrier | Sells | Wants | Limits | A class it does not know |
|---|---|---|---|---|
| **Larkmoor Mutual** (`larkmoor`) | `bop`, `gl`, `wc`; no `wc` in OH, WA, WY | food, shops, beauty salons, offices; new businesses too. Never bars, gas stations or smoke shops | revenue up to 5,000,000 accept, up to 10,000,000 refer; at most 2 losses and 20,000 in three years | asks |
| **Quillhaven Casualty** (`quillhaven`) | `gl`, `auto`, `wc`; no `wc` in OH, WA, WY; no contractors for `gl` in NY | contractors, landscapers, trucking. No roofers in FL | three years under the same owner, or refer when the owner has three years in the trade; payroll up to 750,000 accept, up to 2,000,000 refer; `auto` up to 25 vehicles | declines |
| **Dunmarrow Specialty** (`dunmarrow`) | `gl`, surplus lines | what others decline. No professional offices | every answer is a referral | refers |
| **Fennimoor Fire & Casualty** (`fennimoor`) | `bop`; not in WY | restaurants, shops, small manufacturers. Never gyms | if the building is insured: not older than 25 years unless its systems were renewed in the last 15; more than 1,320 feet (a quarter mile) from the coast; manufacturers without sprinklers refer. Restaurants: three years in business, at most 50% liquor. Shops: more than 50% online refer | declines |
| **Velloway Insurance** (`velloway`) | `bop`, `gl`; not in CA; in FL for policies that start on or after 1 January 2027, renewals from 1 March 2027 | offices, software, clean shops, a few inside trades. Never refers | revenue below 5,000,000; at most 50 employees, contractors 15 | declines |
| **Tarnsey Indemnity** (`tarnsey`) | `wc`; not in OH, WA; WY refer | everyone but roofers and long-haul trucking | payroll up to 1,500,000 accept, up to 5,000,000 refer; no gap in cover where cover was a duty | refers |

## Three things that are real and make this hard

### The code for a business changes every five years

NAICS is the federal code for what a business does. Applications arrive with codes of the 2017 and the 2022 edition. The 2022 edition "created 111 new industries by reclassifying, combining, or splitting 156 NAICS 2017 industries
or their parts" [3]. Three kinds of change matter here [3, 4]:

- **Renumbered**: gas stations with a shop, 447110 to 457110; software publishers, 511210 to 513210. A rule on "starts with 447" stops matching, silently.
- **Merged**: six kinds of clothing shop became 458110.
- **Split**: 453998, other small shops, became parts of 455219, 459991 and 459999. One of the three, 459991, is tobacco and e-cigarette shops, which three of the six carriers decline. 454110, internet and mail-order sellers,
  went to 42 different retail codes, so the 2022 code no longer says that a shop sells online. You have to ask.

A split code cannot be translated. When its parts lead to different answers, the only right answer is a question.

The next edition is close: an update for 2027 was proposed in July 2026 for data on "periods beginning on or after January 1, 2027" [5]. We found no final notice up to 31 December 2026.

The repository knows forty 2022 codes, the 2017 codes that lead to them, and `unknown` for everything else.

### Workers' compensation is different in every state

- **Washington** "does not allow private workers' compensation coverage" [6]. **North Dakota** has "an exclusive state fund" [7]. Ohio also has a state fund; we could not open the state's own page, so there is no source for it here.
- **Wyoming** looks the same and is not: most employers must use the state, but exempt ones "may purchase workers' compensation insurance from private insurers" [8]. So a person has to look.
- **Texas**: "private employers can choose to carry workers' compensation insurance coverage, but it is not required in most cases" [9]. Having had none is not a lapse there.
- **Florida** counts heads: one employee in construction, four elsewhere [10]. **Georgia**: three [11]. Whoever is below may buy it freely, and having had none is not a lapse either.

### There is more than one date

The day of the quote and the day the policy starts are different. A rule belongs to the day the policy starts, and renewals can have their own date: Washington lets an insurer use a different effective date for renewals, at most
sixty days apart [12]. A rule that reads today's date gives a different answer tomorrow.

Age has the same problem. "Three years in business" can mean since the founding, or since the present owner took over. All ages here are whole years up to the day the policy starts. Someone who began on 29 February has the
anniversary on 1 March in a year without a leap day. The age of a building is the difference of the two years.

## The twelve mistakes in the old code

`Appetite::Legacy` is written to behave like code that grew for ten years. Twelve of its answers are wrong, on purpose. The service first repeats all twelve, so that the move changes nothing. Then each is repaired in a rulebook
version of its own, and the people who own the rules can see exactly whose answer changes.

| # | What the old code does | What is right | An applicant that shows it | Old, new | Version |
|---|---|---|---|---|---|
| 1 | a split 2017 code becomes one of its parts | ask which one, where it matters | Larkmoor `bop`, 2017 code 453998, in truth a smoke shop | accept, question | 2 |
| 2 | looks for internet sellers by the code 454110, which was translated away before | ask for the share of online sales | Fennimoor, clothing shop, 80% online | accept, refer | 3 |
| 3 | the list still has the old code of software publishers | the 2022 code | Velloway `gl`, software publisher | **decline, accept** | 4 |
| 4 | excludes gas stations by "starts with 447" | the 2022 code | Larkmoor `gl`, gas station | accept, decline | 5 |
| 5 | revenue up to and including the limit | below the limit | Velloway, revenue of exactly 5,000,000 | accept, decline | 6 |
| 6 | cuts revenue to whole thousands first | whole dollars | Larkmoor, revenue of 5,000,001 | accept, refer | 7 |
| 7 | reads "did not say" as 0 years | ask | Fennimoor, restaurant, no founding date | **decline, question** | 8 |
| 8 | counts years from the founding | from the present owner | Quillhaven, founded 1998, bought last year | accept, refer | 9 |
| 9 | lets unknown sprinklers and an unknown building year pass | ask, if the building is insured | Fennimoor, machine shop, both unknown | accept, question | 10 |
| 10 | the list of state funds has no Wyoming | refer | Tarnsey, Wyoming | accept, refer | 11 |
| 11 | no earlier cover is a lapse, in Texas too | not in Texas | Tarnsey, Texas, never had cover | **decline, accept** | 12 |
| 12 | tests the opening of Florida with the day of the quote | with the day the policy starts, and by kind | Velloway, Florida, quoted 15 December 2026 for 1 January 2027 | **not offered, accept** | 13 |

The four in bold are the dangerous ones: a wrong no. Nobody complains about a quote they never saw.

The exact applicants are in `appetite/rulebooks/history.json`.

## People, licenses and software

Connecticut's law is typical in its words: a person may not "sell, solicit or negotiate insurance" without a license for that line [13]. A program has no license, so it can prepare a quote for somebody who has one. Texas goes further
for automated decisions with consequences: its insurance department "expects a person to review and agree with all decisions before action is taken" [14]. In New York an insurer has to keep an application for six calendar years even when no policy
came of it [15]. That is why a declined application, its rulebook and its answer are stored here too.

## Sources

All were read on 31 December 2026.

1. Legal Information Institute, *binder*: https://www.law.cornell.edu/wex/binder
2. 31 Pa. Code § 124.5: https://www.law.cornell.edu/regulations/pennsylvania/31-Pa-Code-SS-124-5
3. Small Business Administration, size standards for NAICS 2022, Federal Register, 29 September 2022: https://www.govinfo.gov/content/pkg/FR-2022-09-29/pdf/2022-20513.pdf
4. NAICS 2022 matched to NAICS 2017, as published by the Florida Department of Revenue: https://floridarevenue.com/property/Documents/2025NAICScodes.pdf
5. Office of Management and Budget, proposed NAICS updates for 2027, Federal Register, 13 July 2026: https://www.govinfo.gov/content/pkg/FR-2026-07-13/pdf/2026-14086.pdf
6. Washington State Department of Labor & Industries: https://www.lni.wa.gov/insurance/insurance-requirements/do-i-need-a-workers-comp-account/
7. North Dakota Administrative Code 92-01-01: https://ndlegis.gov/api/acdata/pdf/92-01-01.pdf
8. Wyoming Department of Insurance: https://doi.wyo.gov/consumers/workers-comp
9. Texas Department of Insurance: https://www.tdi.texas.gov/wc/employer/index.html
10. Florida Division of Workers' Compensation: https://www.myfloridacfo.com/division/wc/employer/coverage-requirements
11. Georgia State Board of Workers' Compensation: https://sbwc.georgia.gov/employer-information
12. WAC 284-24-115: https://lawfilesext.leg.wa.gov/Law/WACArchive/2024/htm/WAC%20284%20-%2024%20%20CHAPTER/WAC%20284%20-%2024%20-115.htm
13. Connecticut General Statutes, §§ 38a-702a and 38a-702b: https://www.cga.ct.gov/current/pub/chap_701a.htm
14. Texas Department of Insurance, Commissioner's Bulletin B-0003-26, 12 June 2026: https://tdi.texas.gov/bulletins/2026/b-0003-26.html
15. 11 NYCRR 243.2: https://www.law.cornell.edu/regulations/new-york/11-NYCRR-243.2
