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
# WORKLOAD (estimated from the prompt design in ../backend_plan.md; re-measure
# in the pilot with each vendor's token counter)
# ---------------------------------------------------------------------------
# One "respondent" = one synthetic persona answering the 4 vignettes of one
# wave, as a 4-turn conversation (one API request per turn, history resent).
TOPICS        <- 4
PREFIX_W1     <- 650    # shared, cacheable: role-play rules, survey framing, answer format, wave-1 framing
PREFIX_W2     <- 1850   # wave 1 prefix + ~1,200-token course-material primer (instruction simulation)
PERSONA_TOK   <- 150    # persona block (age, gender, L1, prior stats, know/care)
TURN_TOK      <- 160    # one vignette (~70) + three questions (~90)
OUT_TOK       <- 40     # visible JSON answer per turn
RETRY         <- 0.03   # share of requests re-sent (parse failures, refusals, errors)

# Non-prefix input per conversation: turn k resends persona + k vignettes + (k-1) answers
nonprefix_per_conv <- sum(sapply(1:TOPICS, function(k)
  PERSONA_TOK + k * TURN_TOK + (k - 1) * OUT_TOK))          # = 2,440 tokens

# Runs: personas per wave (wave 1, wave 2). 6 wording conditions per wave.
RUNS <- list(
  pilot      = c(60, 60),       # 10 personas per condition per wave
  dev        = c(180, 180),     # 3 prompt-development rounds the size of the pilot
  main       = c(721, 473),     # original study's n per wave (Hill et al., Table 1)
  robustness = c(721, 473),     # same N, alternate persona/prompt wording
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
  p("Google", "Gemini 3.8 Flash", "Batch, until 2026-12-31", 0.375, 0.0375, NA, 1.875, 0, 300),
  p("Google", "Gemini 3.8 Flash", "Standard, until 2026-12-31", 0.75, 0.075, NA, 3.75, 0, 300),
  p("Google", "Gemini 3.8 Flash", "Standard, from 2027-01-01", 1.50, 0.15, NA, 7.50, 0, 300),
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
  p("Mistral", "Mistral Large 4", "Batch (50%, assumed)", 0.35, 0.035, NA, 1.05, 0.9, 0),
  p("Mistral", "Mistral Large 4", "Standard", 0.70, 0.07, NA, 2.10, 0.9, 0),
  p("Mistral", "Z.ai GLM 5.3, hosted by Mistral", "Standard", 1.40, 0.14, NA, 4.40, 0.9, 0)
)
PRICES$label <- sprintf("%s (%s)", PRICES$model, PRICES$mode)

# ---------------------------------------------------------------------------
# COST MODEL
# ---------------------------------------------------------------------------
run_cost <- function(pr, personas, hit = pr$hit, think = pr$think) {
  miss_price <- ifelse(is.na(pr$write), pr$input, pr$write)
  prefix <- c(PREFIX_W1, PREFIX_W2)
  total <- 0
  for (w in 1:2) {
    n <- personas[w]
    req <- n * TOPICS
    total <- total +
      req * prefix[w] * (hit * pr$cached + (1 - hit) * miss_price) +
      n * nonprefix_per_conv * pr$input +
      req * (OUT_TOK + think) * pr$output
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
  "Workload (estimated, not yet measured): main run = %s personas (%s wave 1 + %s wave 2, the original study's n) ",
  "x %d vignettes = %s requests. Each persona is a %d-turn conversation; per request a shared cacheable prefix ",
  "of %s tokens (wave 1) or %s tokens (wave 2, includes the course-material primer), plus %s tokens of persona, ",
  "vignettes and earlier answers on average, and %d visible output tokens; plus %d%% retries."),
  format(sum(RUNS$main), big.mark = ","), RUNS$main[1], RUNS$main[2], TOPICS,
  format(n_main_req, big.mark = ","), TOPICS, format(PREFIX_W1, big.mark = ","),
  format(PREFIX_W2, big.mark = ","), format(nonprefix_per_conv / TOPICS, big.mark = ","),
  OUT_TOK, round(RETRY * 100))

plan_line <- paste0(
  "Main plan = pilot (120 personas) + 3 prompt-development rounds (360) + main run (1,194) + one ",
  "robustness run with alternate prompt wording (1,194). Large-N plan = main plan + a 12,000-persona run ",
  "(1,000 per condition per wave). Every plan is **per model**; RQ3 multiplies it by the number of models.")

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
  "- **Token counts are estimates from the prompt design, not measurements.** The pilot (120 personas) reports exact usage per vendor; re-run this script with measured values before the main run. Tokenizers differ by 10-30% across vendors.",
  "- **Thinking is the largest unknown.** Where a model can't turn thinking off (or it's unverified), the Expected column assumes 300 thinking tokens per request; the +1,000 column is the bound for a model that reasons at length before answering.",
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
    "### A. One main run (1,194 personas, 4,776 requests)", "", run_table(d), "",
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
    "- **No temperature on 3.8 Flash:** Google's docs mark `temperature`, `top_p`, `top_k` as deprecated and ignored. Thinking can't go below `LOW` on 3.8 Flash; Gemini 3.1 Flash-Lite supports `MINIMAL`. 300 thinking tokens per request are assumed for every model except 3.1 Flash-Lite.",
    "- **Prompt-size threshold:** 3.1 Pro Preview charges more above 200K tokens; doesn't apply."),
  extra = c("### C. Against your ~\\$10 Gemini credit", "",
    "Paid (non-free-tier) cost of the main plan. Free-tier models can run the pilot and prompt development for \\$0, which lowers these totals.", "",
    credit_table(PRICES[PRICES$vendor == "Google", ]), ""))

write_vendor("mistral_api_pricing.md", "Mistral (Studio API, incl. Vibe plans): API pricing and cost estimates", "Mistral",
  sprintf("**Source:** [Mistral API pricing](https://docs.mistral.ai/inference/pricing?currency=usd) (Standard tab), [batch docs](https://docs.mistral.ai/capabilities/batch) and [prompt caching docs](https://docs.mistral.ai/inference/conversations/advanced/prompt-caching), **verified %s**. You have about **\\$10 of Mistral credit**; see section C.", VERIFIED),
  c("- **Hosted third-party models:** Mistral's price list includes Z.ai GLM 5.3 Flash (\\$0.15 / \\$0.50), Z.ai GLM 5.3 (\\$1.40 / \\$4.40) and DeepSeek V4.1 Flash 1017 (\\$0.30 / \\$1.20). No peak/off-peak metering is shown on the official page.",
    "- **Mistral Large 4** is listed at \\$0.70 / \\$2.10 on the official page. Third-party trackers show \\$1.36 / \\$4.18 or \\$2.00 input; the official figure is modeled.",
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
                "Mistral Small 4 (Standard)", "Mistral Large 4 (Standard)",
                "Z.ai GLM 5.3 Flash, hosted by Mistral (Standard)", "DeepSeek V4.1 Flash, hosted by Mistral (Standard)")
pi_ <- match(panel_rows, PRICES$label)
panel <- data.frame(`Model (mode)` = panel_rows, Vendor = PRICES$vendor[pi_],
                    `Main plan` = fmt(all_s[pi_, "plan"]), `Large-N plan` = fmt(all_s[pi_, "large_plan"]),
                    check.names = FALSE)
by_vendor <- tapply(all_s[pi_, "plan"], PRICES$vendor[pi_], sum)
by_vendor_l <- tapply(all_s[pi_, "large_plan"], PRICES$vendor[pi_], sum)

# What fits in the user's credits: list of (label, stages, note)
S <- function(label, stages) { i <- match(label, PRICES$label); sum(all_s[i, stages]) }
FULL <- c("pilot", "dev", "main", "robustness")
budget <- data.frame(
  Vendor = c("Mistral", "Mistral", "Mistral", "Mistral", "Google", "Google", "Anthropic", "Anthropic"),
  Model = c("Mistral Small 4 (Standard)", "Z.ai GLM 5.3 Flash, hosted by Mistral (Standard)",
            "DeepSeek V4.1 Flash, hosted by Mistral (Standard)", "Mistral Large 4 (Batch (50%, assumed))",
            "Gemini 3.1 Flash-Lite (Batch)", "Gemini 3.8 Flash (Batch, until 2026-12-31)",
            "Claude Haiku 5.5 (Batch, 1-hour cache)", "Claude Sonnet 5.5 (Batch, 1-hour cache)"),
  What = c("full main plan", "full main plan", "full main plan", "pilot + main run (Standard if Batch is unavailable: see note)",
           "full main plan", "main run only; pilot and prompt dev on the free tier",
           "full main plan", "full main plan"),
  stringsAsFactors = FALSE)
budget$Cost <- mapply(function(l, w) S(l, switch(w,
  "full main plan" = FULL,
  "pilot + main run (Standard if Batch is unavailable: see note)" = c("pilot", "main"),
  "main run only; pilot and prompt dev on the free tier" = "main")), budget$Model, budget$What)
bud_tot <- tapply(budget$Cost, budget$Vendor, sum)
large4_std <- S("Mistral Large 4 (Standard)", c("pilot", "main"))
budget_tbl <- md_table(data.frame(Vendor = budget$Vendor, `Model (mode)` = budget$Model,
                                  `What it covers` = budget$What, Cost = fmt(budget$Cost), check.names = FALSE))
cheap <- PRICES$label[all_s[, "plan"] < 1]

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
  sprintf("- **Your ~\\$10 Mistral credit covers four models** (Mistral Small 4, GLM 5.3 Flash, DeepSeek V4.1 Flash, plus a Mistral Large 4 main run): %s in all. **Your ~\\$10 Gemini credit covers two** (3.1 Flash-Lite in full, 3.8 Flash main run with the pilot on the free tier): %s. Details in [What fits in your credits](#what-fits-in-your-credits).",
          fmt(bud_tot["Mistral"]), fmt(bud_tot["Google"])),
  sprintf("- **Claude has no credit; a \\$15 purchase covers Haiku 5.5 and Sonnet 5.5** via Batch (%s). Haiku alone fits in the \\$5 minimum.", fmt(bud_tot["Anthropic"])),
  sprintf("- **The large-N run (12,000 personas per model) does not fit the credits** except on the cheapest models; the whole 8-model panel costs %s at the original N and %s with the large-N run. Use large N for one or two models at most.", fmt(sum(by_vendor)), fmt(sum(by_vendor_l))),
  "- **Frontier tiers are out of budget for routine use:** Opus 5.5, Fable 5.2, Gemini 4 Neon/Carbon/Argon and 3.1 Pro cost \\$45-\\$163 per main plan.",
  "- **Design constraint, not a cost:** Claude and Gemini 3.8 Flash no longer accept `temperature`. Variation across synthetic respondents has to come from persona sampling, not sampling temperature. See the backend plan.", "",
  "## What fits in your credits", "",
  budget_tbl, "",
  md_table(data.frame(Vendor = names(bud_tot), Total = fmt(bud_tot),
                      Credit = c("none: buy \\$15", "~\\$10", "~\\$10")[match(names(bud_tot), c("Anthropic", "Google", "Mistral"))],
                      check.names = FALSE)), "",
  sprintf("If Mistral's Batch API turns out not to cover Large 4 at 50%%, its pilot + main run at Standard rates costs %s; drop it to a main run on half the personas, or drop DeepSeek, to stay under \\$10. If Gemini 3.8 Flash thinks more than the assumed 300 tokens per request, run its main run on wave 1 first and check spend before wave 2.", fmt(large4_std)), "",
  "## Common method", "",
  paste0("- ", workload_line),
  "- **Cost per request** = shared prefix tokens x (hit x cached price + miss x input price, or the cache-write price where one is charged) + other input tokens x input price + (output + thinking tokens) x output price.",
  "- **Cache hit:** assumed 90% for Claude and Mistral; 0% for Gemini (prompts are below its 4,096-token minimum).",
  "- **Thinking:** off where the model allows it; otherwise 300 tokens per request assumed (marked in each vendor doc).",
  paste0("- ", plan_line), "",
  "## Comparison: all modeled options, cheapest main run first", "",
  md_table(cmp), "",
  "## Recommended multi-model panel for RQ3", "",
  "Two models per vendor plus the two hosted open-weight-family models, so the paper can compare across vendors and model sizes. Each row is one model's full plan.", "",
  md_table(panel), "",
  md_table(data.frame(Vendor = names(by_vendor), `Panel main plan` = fmt(by_vendor),
                      `Panel large-N plan` = fmt(by_vendor_l), check.names = FALSE)), "",
  sprintf("**Whole panel:** %s for the main plan, %s with the large-N run.", fmt(sum(by_vendor)), fmt(sum(by_vendor_l))), "",
  CAVEATS)
writeLines(overview, file.path(out_dir, "API_pricing.md"))
cat("Wrote docs to", out_dir, "\n")
