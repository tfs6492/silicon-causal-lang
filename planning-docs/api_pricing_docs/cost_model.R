# cost_model.R
# Generates the API pricing docs in this folder from one price table and one
# workload model, so every vendor's numbers are comparable.
#
#   Rscript planning-docs/api_pricing_docs/cost_model.R
#
# Edit the PRICES or WORKLOAD sections and re-run; do not hand-edit the .md files.
# Prices verified online on VERIFIED (sources listed in each vendor doc).

VERIFIED <- "2026-12-01"
out_dir <- local({
  args <- commandArgs(trailingOnly = FALSE)
  f <- sub("^--file=", "", args[grep("^--file=", args)])
  if (length(f)) dirname(normalizePath(f)) else "."
})

# ---------------------------------------------------------------------------
# WORKLOAD (MEASURED in the 2026-12-01 smoke test: one Wave 1 and one Wave 2
# persona, full 4-turn conversations, on Claude Haiku 5.5, Gemini 3.1
# Flash-Lite and Mistral Small 4; prompt version 0c1d44a4c3)
# ---------------------------------------------------------------------------
# One "respondent" = one synthetic persona answering the 4 survey pages of one
# wave, as a 4-turn conversation (one API request per turn, history resent).
# Each page = vignette + 6 questions with all answer options.
TOPICS <- 4
RETRY  <- 0.03   # share of requests re-sent (parse failures, refusals, errors)

# Per vendor and wave (w1, w2):
#   prefix    = shared, cacheable tokens per request (instructions + wave block)
#   nonprefix = all other input tokens summed over the 4 turns of one conversation
#   out       = visible output tokens per request (JSON answer)
# Claude counts the same text as more tokens (tokenizer + structured-output
# overhead). Gemini/Mistral totals were measured; their prefix split is approximate.
WORKLOAD <- list(
  Anthropic = list(prefix = c(1084, 1906), nonprefix = c(6457, 6402), out = 49),
  Google    = list(prefix = c(600, 1135),  nonprefix = c(4476, 4348), out = 54),
  Mistral   = list(prefix = c(600, 1135),  nonprefix = c(4495, 4399), out = 44)
)
OUT_TOK <- 49    # used in text only

# Runs: personas per wave (wave 1, wave 2). 6 wording conditions per wave.
RUNS <- list(
  pilot      = c(60, 60),       # 10 personas per condition per wave
  dev        = c(180, 180),     # 3 prompt-development rounds the size of the pilot
  main       = c(664, 473),     # wave 1: every consenting student (one persona each); wave 2: paper Table 1 n
  robustness = c(664, 473),     # same personas, topic order randomized
  large      = c(6000, 6000)    # 1,000 personas per condition per wave
)
RUN_LABEL <- c(pilot = "Pilot", dev = "Prompt dev", main = "Main run",
               robustness = "Robustness run", large = "Large-N run")

# ---------------------------------------------------------------------------
# PRICES (USD per 1M tokens). write = price for prefix tokens on a cache miss
# (NA = plain input price). hit = expected share of prefix tokens read from cache.
# think = thinking tokens per request in the "Expected" estimate.
# ---------------------------------------------------------------------------
p <- function(vendor, model, mode, input, cached, write, output, hit, think, note = "")
  data.frame(vendor, model, mode, input, cached, write, output, hit, think, note,
             stringsAsFactors = FALSE)

PRICES <- rbind(
  # Anthropic: platform.claude.com/docs/en/about-claude/pricing
  p("Anthropic", "Claude Haiku 5.5", "Batch, 1-hour cache", 0.05, 0.005, 0.10, 0.25, 0.9, 0),
  p("Anthropic", "Claude Haiku 5.5", "Standard, 5-min cache", 0.10, 0.01, 0.125, 0.50, 0.9, 0),
  p("Anthropic", "Claude Sonnet 5.5", "Batch, 1-hour cache", 1.00, 0.05, 2.00, 5.00, 0.9, 0),
  p("Anthropic", "Claude Sonnet 5.5", "Standard, 5-min cache", 2.00, 0.10, 2.50, 10.00, 0.9, 0),
  p("Anthropic", "Claude Opus 5.5", "Batch, 1-hour cache", 2.00, 0.10, 4.00, 10.00, 0.9, 300),
  p("Anthropic", "Claude Fable 5.2", "Batch, 1-hour cache", 4.00, 0.10, 8.00, 20.00, 0.9, 300),
  # Google: aistudio.google.com/docs/pricing (prefix < 4,096 tokens -> no implicit caching)
  p("Google", "Gemini 3.1 Flash-Lite", "Batch", 0.125, 0.0125, NA, 0.75, 0, 0),
  p("Google", "Gemini 3.1 Flash-Lite", "Standard", 0.25, 0.025, NA, 1.50, 0, 0),
  p("Google", "Gemini 3.5 Flash-Lite", "Batch", 0.15, 0.015, NA, 1.25, 0, 300),
  p("Google", "Gemini 3.5 Flash-Lite", "Standard", 0.30, 0.03, NA, 2.50, 0, 300),
  p("Google", "Gemini 3.8 Flash", "Batch, until 2026-12-31", 0.375, 0.0375, NA, 1.875, 0, 0),
  p("Google", "Gemini 3.8 Flash", "Standard, until 2026-12-31", 0.75, 0.075, NA, 3.75, 0, 0),
  p("Google", "Gemini 3.8 Flash", "Standard, from 2027-01-01", 1.50, 0.15, NA, 7.50, 0, 0),
  p("Google", "Gemini 4 Hydrogen", "Batch", 0.75, 0.0375, NA, 3.75, 0, 300),
  p("Google", "Gemini 4 Hydrogen", "Standard", 1.50, 0.075, NA, 7.50, 0, 300),
  p("Google", "Gemini 3.1 Pro Preview", "Batch", 1.00, 0.20, NA, 6.00, 0, 300),
  p("Google", "Gemini 4 Neon", "Batch", 1.50, 0.075, NA, 7.50, 0, 300),
  p("Google", "Gemini 4 Carbon", "Batch", 2.00, 0.10, NA, 10.00, 0, 300),
  p("Google", "Gemini 4 Carbon", "Standard", 4.00, 0.20, NA, 20.00, 0, 300),
  p("Google", "Gemini 4 Argon", "Batch", 2.00, 0.10, NA, 10.00, 0, 300),
  # Mistral: docs.mistral.ai/inference/pricing (Standard tab); batch = 50% per
  # docs.mistral.ai/capabilities/batch, per-model batch prices not shown
  p("Mistral", "Mistral Small 4", "Batch (50%, assumed)", 0.075, 0.0075, NA, 0.30, 0.9, 0),
  p("Mistral", "Mistral Small 4", "Standard", 0.15, 0.015, NA, 0.60, 0.9, 0),
  p("Mistral", "Ministral 3 (14B)", "Standard", 0.20, 0.02, NA, 0.20, 0.9, 0),
  p("Mistral", "Z.ai GLM 5.3 Flash, hosted by Mistral", "Standard", 0.15, 0.03, NA, 0.50, 0.9, 0),
  p("Mistral", "DeepSeek V4.1 Flash, hosted by Mistral", "Standard", 0.30, 0.007, NA, 1.20, 0.9, 0),
  p("Mistral", "Mistral Large 4", "Batch (50%, assumed)", 0.35, 0.035, NA, 1.05, 0.9, 1400),
  p("Mistral", "Mistral Large 4", "Standard", 0.70, 0.07, NA, 2.10, 0.9, 1400),
  p("Mistral", "Z.ai GLM 5.3, hosted by Mistral", "Standard", 1.40, 0.14, NA, 4.40, 0.9, 0)
)
PRICES$label <- sprintf("%s (%s)", PRICES$model, PRICES$mode)

# ---------------------------------------------------------------------------
# COST MODEL
# ---------------------------------------------------------------------------
run_cost <- function(pr, personas, hit = pr$hit, think = pr$think) {
  miss_price <- ifelse(is.na(pr$write), pr$input, pr$write)
  wl <- WORKLOAD[[pr$vendor]]
  total <- 0
  for (w in 1:2) {
    n <- personas[w]
    req <- n * TOPICS
    total <- total +
      req * wl$prefix[w] * (hit * pr$cached + (1 - hit) * miss_price) +
      n * wl$nonprefix[w] * pr$input +
      req * (wl$out + think) * pr$output
  }
  total * (1 + RETRY) / 1e6
}

fmt <- function(x) {
  ifelse(x < 0.1, sprintf("\\$%.3f", x),
  ifelse(x < 10, sprintf("\\$%.2f", x),
         paste0("\\$", formatC(round(x), format = "d", big.mark = ","))))
}

stage <- function(pr) {
  s <- sapply(names(RUNS), function(r) run_cost(pr, RUNS[[r]]))
  s["plan"] <- sum(s[c("pilot", "dev", "main", "robustness")])
  s["large_plan"] <- s["plan"] + s["large"]
  s
}

md_table <- function(df) {
  c(paste0("| ", paste(names(df), collapse = " | "), " |"),
    paste0("|", paste(rep("----", ncol(df)), collapse = "|"), "|"),
    apply(df, 1, function(r) paste0("| ", paste(r, collapse = " | "), " |")))
}

n_main_req <- sum(RUNS$main) * TOPICS
workload_line <- sprintf(paste0(
  "Workload (**measured** in the 2026-12-01 smoke test, full 4-turn conversations): main run = %s personas ",
  "(%s wave 1 = every consenting student + %s wave 2, the paper's n) x %d survey pages = %s requests. Each persona is a %d-turn ",
  "conversation; each page shows a vignette and six questions with all answer options, and earlier pages are resent. ",
  "On Claude a request averages a %s/%s-token cached prefix (wave 1/wave 2) plus ~1,600 other input tokens and ",
  "49 output tokens; Gemini and Mistral count the same prompts as ~1,700-2,200 input tokens in total and 44-54 ",
  "output tokens. Plus %d%% retries."),
  format(sum(RUNS$main), big.mark = ","), RUNS$main[1], RUNS$main[2], TOPICS,
  format(n_main_req, big.mark = ","), TOPICS, format(WORKLOAD$Anthropic$prefix[1], big.mark = ","),
  format(WORKLOAD$Anthropic$prefix[2], big.mark = ","), round(RETRY * 100))

plan_line <- sprintf(paste0(
  "Main plan = pilot (120 personas) + 3 prompt-development rounds (360) + main run (%s) + one ",
  "robustness run with randomized topic order (%s). Large-N plan = main plan + a 12,000-persona run ",
  "(1,000 per condition per wave). Every plan is **per model**; RQ3 multiplies it by the number of models."), format(sum(RUNS$main), big.mark = ","), format(sum(RUNS$robustness), big.mark = ","))

price <- function(x) {  # $0.10, $0.0075, $2.00 (at least 2 decimals, no trailing zeros beyond)
  s <- sub("0+$", "", sprintf("%.4f", x))
  dec <- nchar(sub("^[^.]*\\.", "", s))
  paste0("\\$", ifelse(dec < 2, sprintf("%.2f", x), s))
}

rates_table <- function(d) {
  md_table(data.frame(
    Model = d$model, Mode = d$mode,
    Input = price(d$input),
    `Cached input (read)` = price(d$cached),
    `Cache write` = ifelse(is.na(d$write), "none", price(d$write)),
    `Output (incl. thinking)` = price(d$output),
    check.names = FALSE))
}

run_table <- function(d) {
  rows <- lapply(seq_len(nrow(d)), function(i) {
    pr <- d[i, ]
    m <- run_cost(pr, RUNS$main)
    data.frame(
      `Model (mode)` = pr$label,
      `Thinking assumed` = ifelse(pr$think > 0, paste0(pr$think, "/request"), "off"),
      Expected = fmt(m),
      `No cache` = fmt(run_cost(pr, RUNS$main, hit = 0)),
      `+1,000 thinking` = fmt(run_cost(pr, RUNS$main, think = pr$think + 1000)),
      `Per 1,000 requests` = fmt(m / n_main_req * 1000),
      check.names = FALSE)
  })
  md_table(do.call(rbind, rows))
}

stage_table <- function(d) {
  rows <- lapply(seq_len(nrow(d)), function(i) {
    s <- stage(d[i, ])
    data.frame(`Model (mode)` = d$label[i], Pilot = fmt(s["pilot"]), `Prompt dev` = fmt(s["dev"]),
               `Main run` = fmt(s["main"]), Robustness = fmt(s["robustness"]),
               `**Main plan total**` = paste0("**", fmt(s["plan"]), "**"),
               `Large-N run` = fmt(s["large"]), `Large-N plan total` = fmt(s["large_plan"]),
               check.names = FALSE)
  })
  md_table(do.call(rbind, rows))
}

credit_table <- function(d, credit = 10) {
  rows <- lapply(seq_len(nrow(d)), function(i) {
    s <- stage(d[i, ])
    data.frame(`Model (mode)` = d$label[i], `Main plan` = fmt(s["plan"]),
               `Share of \\$10` = sprintf("%.0f%%", 100 * s["plan"] / credit),
               `Main runs per \\$10` = formatC(floor(credit / s["main"]), format = "d", big.mark = ","),
               `Large-N plan fits?` = ifelse(s["large_plan"] <= credit, "yes", sprintf("no (%s)", fmt(s["large_plan"]))),
               check.names = FALSE)
  })
  md_table(do.call(rbind, rows))
}

CAVEATS <- c(
  "## Caveats", "",
  "- **Token counts come from a 2-persona smoke test,** not a full pilot. The pilot (120 personas) gives better averages; re-run this script with them before the main run. Any prompt change also changes these counts.",
  "- **Thinking dominates cost where it can't be turned off.** Measured values are used where tested; untested models that always think are assumed at 300 tokens per request, and the +1,000 column is the bound for one that reasons at length.",
  "- **Caching is assumed** (90% of prefix tokens) for Claude and Mistral; the no-cache column is the bound. Gemini's implicit caching needs 4,096+ input tokens on Gemini 3/4 models, which our prompts don't reach, so Gemini is modeled without caching.",
  "- **Prices change.** Re-check the vendor's page before the main run; dates of announced changes are in each vendor doc.")

header <- function(title, source_lines) c(
  paste0("# ", title), "",
  "Part of the API pricing set for the silicon-sampling study (see [API_pricing.md](API_pricing.md)). **Generated by [`cost_model.R`](cost_model.R); edit the price table there and re-run instead of editing this file.**", "",
  source_lines, "")

write_vendor <- function(file, title, vendor, source_lines, notes, extra = NULL) {
  d <- PRICES[PRICES$vendor == vendor, ]
  d <- d[order(sapply(seq_len(nrow(d)), function(i) run_cost(d[i, ], RUNS$main))), ]
  txt <- c(header(title, source_lines),
    "## Rates (USD per 1M tokens)", "", rates_table(d), "",
    "## Billing notes that matter for this project", "", notes, "",
    "## Cost estimates for this project", "", workload_line, "",
    sprintf("### A. One main run (%s personas, %s requests)", format(sum(RUNS$main), big.mark = ","), format(n_main_req, big.mark = ",")), "", run_table(d), "",
    "### B. By stage of the plan", "", plan_line, "", stage_table(d), "",
    extra, CAVEATS)
  writeLines(txt, file.path(out_dir, file))
}

# ---------------------------------------------------------------------------
# VENDOR DOCS
# ---------------------------------------------------------------------------
write_vendor("claude_api_pricing.md", "Anthropic Claude: API pricing and cost estimates", "Anthropic",
  sprintf("**Source:** [Anthropic pricing docs](https://platform.claude.com/docs/en/about-claude/pricing) (model, batch, caching and long-context tables), **verified %s**.", VERIFIED),
  c("- **Batch discount:** 50% off input and output; stacks with prompt caching. Results usually within an hour, guaranteed within 24 hours.",
    "- **Caching:** minimum cacheable prefix is 512 tokens on all four models, so both wave prefixes (650 and 1,850 tokens) qualify. Writes cost 1.25x input (5-minute) or 2x (1-hour); reads 0.1x on Haiku 5.5, 0.05x on Sonnet 5.5 and Opus 5.5, 0.025x on Fable 5.2. Use the 1-hour cache with Batch, because batch requests run spread over time.",
    "- **No temperature:** the current API version rejects `temperature`, `top_p` and `top_k` on every model, so response variation comes only from the model's default sampling and the persona. This is a design constraint, not just a cost note (see the backend plan).",
    "- **Thinking:** Haiku 5.5 can run with thinking disabled (effort `high` or below); Sonnet 5.5 can switch it off with `thinking: {type: \"between_tools\"}`. Opus 5.5 and Fable 5.2 always think, so 300 thinking tokens per request are assumed at `low` effort.",
    "- **Long prompts:** Haiku 5.5 prices rise above 100,000 prompt tokens; ours are under 3,000.",
    "- **No free tier or free credits:** the minimum credit purchase is \\$5.",
    "- **Data residency:** US-only inference (`inference_geo: \"us\"`) costs 1.1x; not needed here."))

write_vendor("gemini_api_pricing.md", "Google Gemini: API pricing and cost estimates", "Google",
  sprintf("**Source:** [Gemini API pricing](https://aistudio.google.com/docs/pricing) and [context caching docs](https://aistudio.google.com/docs/caching), **verified %s**. You have about **\\$10 of Gemini credit**; see section C.", VERIFIED),
  c("- **Free tier:** Gemini 3.1 Flash-Lite, 3.5 Flash-Lite, 3.8 Flash and 4 Hydrogen have a free tier (Standard mode, rate-limited); Gemini 4 Carbon, Argon, Neon and 3.1 Pro Preview don't. Free-tier data may be used by Google to improve its products, which is acceptable for synthetic personas but should be stated in the paper. The free tier can carry the pilot and prompt development at zero cost.",
    "- **Announced price changes:** Gemini 4 Carbon and Argon doubled on 2026-12-01 (now \\$4.00 / \\$20.00 Standard). Gemini 3.8 Flash doubles on 2027-01-01 (\\$0.75 / \\$3.75 to \\$1.50 / \\$7.50). Run the 3.8 Flash main study before January if possible.",
    "- **Batch and Flex** are 50% off Standard on every listed model; Priority costs 1.8x.",
    "- **Caching:** implicit caching is automatic but needs at least 4,096 input tokens on Gemini 3 and 4 models. Our prompts are under 3,000 tokens, so no cache discount is modeled. Padding the prefix past 4,096 tokens would cost more than it saves.",
    "- **No temperature on 3.8 Flash:** Google's docs mark `temperature`, `top_p`, `top_k` as deprecated and ignored. Thinking can't go below `LOW` on 3.8 Flash; Gemini 3.1 Flash-Lite supports `MINIMAL`. In the smoke test both reported 0 thinking tokens at those settings; 300 per request is assumed for the untested Gemini models.",
    "- **Prompt-size threshold:** 3.1 Pro Preview charges more above 200K tokens; doesn't apply."),
  extra = c("### C. Against your ~\\$10 Gemini credit", "",
    "Paid (non-free-tier) cost of the main plan. Free-tier models can run the pilot and prompt development for \\$0, which lowers these totals.", "",
    credit_table(PRICES[PRICES$vendor == "Google", ]), ""))

write_vendor("mistral_api_pricing.md", "Mistral (Studio API, incl. Vibe plans): API pricing and cost estimates", "Mistral",
  sprintf("**Source:** [Mistral API pricing](https://docs.mistral.ai/inference/pricing?currency=usd) (Standard tab), [batch docs](https://docs.mistral.ai/capabilities/batch) and [prompt caching docs](https://docs.mistral.ai/inference/conversations/advanced/prompt-caching), **verified %s**. You have about **\\$10 of Mistral credit**; see section C.", VERIFIED),
  c("- **Hosted third-party models:** Mistral's price list includes Z.ai GLM 5.3 Flash (\\$0.15 / \\$0.50), Z.ai GLM 5.3 (\\$1.40 / \\$4.40) and DeepSeek V4.1 Flash 1017 (\\$0.30 / \\$1.20). No peak/off-peak metering is shown on the official page.",
    "- **Mistral Large 4** is listed at \\$0.70 / \\$2.10 on the official page (third-party trackers show \\$1.36 / \\$4.18). **It always reasons:** it rejects `reasoning_effort: none`, and at `low` it wrote ~1,400 reasoning tokens per survey page in the smoke test, which makes it the most expensive Mistral option here.",
    "- **Reasoning settings that work** (smoke test): Mistral Small 4 and DeepSeek V4.1 Flash accept `reasoning_effort: none`; GLM 5.3 Flash accepts only `low`/`high`/`max`, and at `low` produced no reasoning tokens.",
    "- **Batch:** 50% off per the batch docs, but the pricing page doesn't show per-model batch prices and the batch docs don't say whether the hosted GLM/DeepSeek models are eligible. Batch is modeled only for Mistral's own models and marked as assumed.",
    "- **Caching:** cached tokens bill at 10% of input unless the price list says otherwise (20% for GLM 5.3 Flash, about 2% for DeepSeek V4.1 Flash). Cache blocks are 64 tokens; set the same `prompt_cache_key` on requests that share a prefix. Mistral Small 4 and Ministral have no cached price listed, so 10% is assumed.",
    "- **Vibe / student plan:** the Vibe Education plan is a chat/coding subscription. Whether it includes Studio API credit is contradictory across sources (one third-party says \\$15/month; another says none). Mistral's docs say plan allowances are shared across Studio, the API and Vibe Code. Treat your ~\\$10 balance as the budget and check the Admin Panel's billing tab.",
    "- **Temperature is supported** on Mistral's chat completions API (not re-verified for the hosted GLM/DeepSeek models)."),
  extra = c("### C. Against your ~\\$10 Mistral credit", "",
    credit_table(PRICES[PRICES$vendor == "Mistral", ]), ""))

# ---------------------------------------------------------------------------
# OVERVIEW
# ---------------------------------------------------------------------------
all_s <- t(sapply(seq_len(nrow(PRICES)), function(i) stage(PRICES[i, ])))
ord <- order(all_s[, "main"])
cmp <- data.frame(
  Vendor = PRICES$vendor[ord], `Model (mode)` = PRICES$label[ord],
  `Main run` = fmt(all_s[ord, "main"]),
  `No cache` = fmt(sapply(ord, function(i) run_cost(PRICES[i, ], RUNS$main, hit = 0))),
  `+1,000 thinking` = fmt(sapply(ord, function(i) run_cost(PRICES[i, ], RUNS$main, think = PRICES$think[i] + 1000))),
  `Main plan total` = fmt(all_s[ord, "plan"]),
  `Large-N plan total` = fmt(all_s[ord, "large_plan"]),
  check.names = FALSE)

panel_rows <- c("Claude Haiku 5.5 (Batch, 1-hour cache)", "Claude Sonnet 5.5 (Batch, 1-hour cache)",
                "Gemini 3.8 Flash (Batch, until 2026-12-31)", "Gemini 3.1 Flash-Lite (Batch)",
                "Mistral Small 4 (Standard)",
                "Z.ai GLM 5.3 Flash, hosted by Mistral (Standard)", "DeepSeek V4.1 Flash, hosted by Mistral (Standard)")
pi_ <- match(panel_rows, PRICES$label)
panel <- data.frame(`Model (mode)` = panel_rows, Vendor = PRICES$vendor[pi_],
                    `Main plan` = fmt(all_s[pi_, "plan"]), `Large-N plan` = fmt(all_s[pi_, "large_plan"]),
                    check.names = FALSE)
by_vendor <- tapply(all_s[pi_, "plan"], PRICES$vendor[pi_], sum)
by_vendor_l <- tapply(all_s[pi_, "large_plan"], PRICES$vendor[pi_], sum)

# What fits in the user's credits: model, stages paid for, description
S <- function(label, stages) { i <- match(label, PRICES$label); sum(all_s[i, stages]) }
FULL <- c("pilot", "dev", "main", "robustness")
BUDGET <- list(
  list("Mistral", "Mistral Small 4 (Standard)", FULL, "full main plan"),
  list("Mistral", "Z.ai GLM 5.3 Flash, hosted by Mistral (Standard)", FULL, "full main plan"),
  list("Mistral", "DeepSeek V4.1 Flash, hosted by Mistral (Standard)", c("pilot", "main"), "pilot + main run"),
  list("Google", "Gemini 3.1 Flash-Lite (Batch)", FULL, "full main plan"),
  list("Google", "Gemini 3.8 Flash (Batch, until 2026-12-31)", "main", "main run; pilot and prompt dev on the free tier"),
  list("Anthropic", "Claude Haiku 5.5 (Batch, 1-hour cache)", FULL, "full main plan"),
  list("Anthropic", "Claude Sonnet 5.5 (Batch, 1-hour cache)", "main", "main run (prompt frozen on Haiku)"))
budget <- data.frame(Vendor = sapply(BUDGET, `[[`, 1), Model = sapply(BUDGET, `[[`, 2),
                     What = sapply(BUDGET, `[[`, 4), stringsAsFactors = FALSE)
budget$Cost <- sapply(BUDGET, function(b) S(b[[2]], b[[3]]))
bud_tot <- tapply(budget$Cost, budget$Vendor, sum)
large4 <- S("Mistral Large 4 (Batch (50%, assumed))", "main")
large4_std <- S("Mistral Large 4 (Standard)", "main")
frontier <- all_s[match(c("Claude Opus 5.5 (Batch, 1-hour cache)", "Claude Fable 5.2 (Batch, 1-hour cache)",
                          "Gemini 4 Neon (Batch)", "Gemini 4 Carbon (Standard)", "Gemini 3.1 Pro Preview (Batch)"),
                        PRICES$label), "plan"]
budget_tbl <- md_table(data.frame(Vendor = budget$Vendor, `Model (mode)` = budget$Model,
                                  `What it covers` = budget$What, Cost = fmt(budget$Cost), check.names = FALSE))

overview <- c(
  "# API pricing docs: silicon sampling of causal-language vignettes", "",
  sprintf("Rate sheets and cost estimates for the three API vendors considered for the silicon-sampling replication of Hill et al. (2024). All docs here are **generated by [`cost_model.R`](cost_model.R)** from one price table and one workload model, so numbers are comparable. Prices **verified online %s**. The backend design these numbers assume is in [../backend_plan.md](../backend_plan.md).", VERIFIED), "",
  md_table(data.frame(Vendor = c("Anthropic Claude", "Google Gemini", "Mistral (Studio API; Mistral models plus GLM and DeepSeek hosted by Mistral)"),
    Doc = c("[claude_api_pricing.md](claude_api_pricing.md)", "[gemini_api_pricing.md](gemini_api_pricing.md)", "[mistral_api_pricing.md](mistral_api_pricing.md)"),
    `Your credit` = c("none (min. purchase \\$5)", "~\\$10, plus free tier on Flash/Flash-Lite/Hydrogen", "~\\$10"),
    check.names = FALSE)), "",
  "## Bottom line", "",
  sprintf("- **At the original sample size the study is cheap per model.** A full main plan (pilot, prompt development, main run, robustness run) costs %s on Claude Haiku 5.5 (Batch), %s on Mistral Small 4, %s on Gemini 3.1 Flash-Lite (Batch) and %s on Gemini 3.8 Flash (Batch).",
          fmt(S("Claude Haiku 5.5 (Batch, 1-hour cache)", FULL)), fmt(S("Mistral Small 4 (Standard)", FULL)),
          fmt(S("Gemini 3.1 Flash-Lite (Batch)", FULL)), fmt(S("Gemini 3.8 Flash (Batch, until 2026-12-31)", FULL))),
  sprintf("- **Your ~\\$10 Mistral credit covers three models** (Mistral Small 4 and GLM 5.3 Flash in full, DeepSeek V4.1 Flash pilot + main run): %s. **Your ~\\$10 Gemini credit covers two** (3.1 Flash-Lite in full, 3.8 Flash main run with the pilot on the free tier): %s. Details in [What fits in your credits](#what-fits-in-your-credits).",
          fmt(bud_tot["Mistral"]), fmt(bud_tot["Google"])),
  sprintf("- **Mistral Large 4 doesn't fit.** It can't turn reasoning off (lowest level `low`) and used ~1,400 output tokens per page in the smoke test, so one main run costs %s at Standard rates (%s if Batch applies).", fmt(large4_std), fmt(large4)),
  sprintf("- **Claude has no credit; a \\$15 purchase covers Haiku 5.5 in full plus a Sonnet 5.5 main run** via Batch (%s). Haiku alone fits in the \\$5 minimum.", fmt(bud_tot["Anthropic"])),
  sprintf("- **The large-N run (12,000 personas per model) does not fit the credits** except on the cheapest models (about \\$7 on Haiku 5.5 Batch). Use large N for one model at most."),
  sprintf("- **Frontier tiers are out of budget:** Opus 5.5, Fable 5.2, Gemini 4 Neon/Carbon and 3.1 Pro cost %s-%s per main plan.", fmt(min(frontier)), fmt(max(frontier))),
  "- **Design constraint, not a cost:** Claude and Gemini 3.8 Flash no longer accept `temperature`. Variation across synthetic respondents has to come from persona sampling, not sampling temperature. See the backend plan.", "",
  "## What fits in your credits", "",
  budget_tbl, "",
  md_table(data.frame(Vendor = names(bud_tot), Total = fmt(bud_tot),
                      Credit = c("none: buy \\$15", "~\\$10", "~\\$10")[match(names(bud_tot), c("Anthropic", "Google", "Mistral"))],
                      check.names = FALSE)), "",
  "The runner enforces a hard spending cap per vendor (config/models.yaml), so a model that turns out more expensive than modeled stops before it overspends. Run wave 1 first on any model you're unsure about and check the logged spend before wave 2.", "",
  "## Common method", "",
  paste0("- ", workload_line),
  "- **Cost per request** = shared prefix tokens x (hit x cached price + miss x input price, or the cache-write price where one is charged) + other input tokens x input price + (output + thinking tokens) x output price.",
  "- **Cache hit:** assumed 90% for Claude (measured: every request after the first read the prefix from cache) and Mistral (measured: intermittent); 0% for Gemini (prompts are below its 4,096-token minimum).",
  "- **Thinking:** measured where tested (0 for Haiku 5.5, Sonnet 5.5, Gemini 3.1 Flash-Lite, Gemini 3.8 Flash at `LOW`, Mistral Small 4, GLM 5.3 Flash, DeepSeek V4.1 Flash; ~1,400 for Mistral Large 4 at `low`); 300 tokens per request assumed for untested models that can't turn it off.",
  paste0("- ", plan_line), "",
  "## Comparison: all modeled options, cheapest main run first", "",
  md_table(cmp), "",
  "## Recommended multi-model panel for RQ3", "",
  "Two models each from Anthropic and Google, Mistral Small 4, and the two hosted open-weight-family models (GLM, DeepSeek), so the paper can compare across vendors and model sizes. Mistral Large 4 is left out because of its reasoning cost. Each row is one model's *full* plan; the credit-constrained version is in [What fits in your credits](#what-fits-in-your-credits).", "",
  md_table(panel), "",
  md_table(data.frame(Vendor = names(by_vendor), `Panel main plan` = fmt(by_vendor),
                      `Panel large-N plan` = fmt(by_vendor_l), check.names = FALSE)), "",
  sprintf("**Whole panel:** %s for the main plan, %s with the large-N run.", fmt(sum(by_vendor)), fmt(sum(by_vendor_l))), "",
  CAVEATS)
writeLines(overview, file.path(out_dir, "API_pricing.md"))
cat("Wrote docs to", out_dir, "\n")
