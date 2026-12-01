# Silicon-Sampling Project Proposal: Causal Language and LLMs

## Research Questions

I would like to propose a silicon-sampling project building on *"Causal Language and Statistics Instruction: Evidence from a Randomized Experiment"* (Hill, Perrett, Hancock, Win, Bergner). Consequently, my research questions are:

1.  Does the choice of wording when describing study results impact the level of causal attribution for LLMs?
2.  Is the choice of topic of study results associated with level of causal attribution for LLMs?
3.  How much will these results differ from findings on human students, and how does the deviation break down across models?\*

> \* *To be determined whether this third research question should come down to open- vs. closed-source models, or a comparison of a variety of frontier models used through API access.*

------------------------------------------------------------------------

## Methods

Analogously to the original paper, I would apply the following methods:

1.  Finding descriptive differences across vignette topics, leveraging boxplots to examine variation in causal attribution.
2.  Finding differences across experimental conditions, similarly using boxplots.
3.  Estimating the effect of experimental condition and context using a multilevel linear regression analysis with mixed effects modeling.
4.  Testing for treatment effect moderation.

------------------------------------------------------------------------

## Data, Design, and Context

### Treatment

The treatment consists of wording conditions, where LLMs will be randomized to be exposed to one of several options for the wording of a description of hypothetical study findings. Each LLM will be presented with vignettes on each of four different topics about hypothetical data that had been collected on a given sample of individuals where a relationship between two variables was observed.

### Outcome

The outcome is the level of causal attribution. LLMs will identify on a continuous (`0-100`) scale how confident they are that the explanatory variable in the vignette made the outcome happen.

### Covariates & Model Structure

The covariates in the original study—age, gender identity, English L1 status, prior statistics training/coursework, extent to which the student cares about the vignette topic, and extent to which the student knows about the vignette topic—would remain intact, as each instantiation of an LLM would receive a system prompt delineating their covariate values, through sampling from the empirical covariate distribution of the original dataset. Synthetic respondent ID and Vignette topics would be included as random effects in the Bayesian multilevel linear regression models to account for the within-persona dependencies and multiple comparisons.

### Contextual Challenges & Limitations

The biggest contextual challenge of the original study is the two-wave structure, where wave 1 occurred at the start of the semester and wave 2 at week 14 after instruction. There are ways I can adjust for this, such as through prompt engineering or fine-tuning using course materials. E.g., the prompt engineering can involve prompting the LLM to act as an introductory (Wave 1) or post-instruction student (Wave 2). Of course, I recognize that discussing these adjustments will be key to any limitations section. Otherwise, I do not have an instrument and RDD is not appropriate.
