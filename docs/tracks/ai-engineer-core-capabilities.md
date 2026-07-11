# AI Engineer Core Capabilities Track

Status: Draft starter track
Version: 0.1
Source reference: "AI Engineer Core Track: LLM Engineering, RAG, QLoRA, Agents" in Udemy Business, reviewed 2026-06-28.

This track is an application-first capability map for becoming a practical AI engineer. It is aligned to the course's visible structure and selected project/challenge lectures, with each node reframed around what a learner can build, evaluate, deploy, or explain with evidence.

## Track Principle

An AI engineering capability is unlocked by demonstrated ability, not by watching lectures.

The user may log course completion as exposure evidence, but shareable achievements should require artifacts such as working apps, notebooks, evaluations, deployments, experiment reports, or documented design decisions.

## Course Reference Strategy

This track can support three permission levels:

- Unlicensed draft: use the course as research input for project shape, sequencing, and evidence ideas without reproducing proprietary lesson content, code, notebooks, transcripts, or instructor wording.
- Authorized reference: with permission from the author, explicitly reference the course as recommended learning material for reaching the capabilities in this track.
- Partnered track: with deeper collaboration, include official course-aligned milestones, resource links, instructor-approved project descriptions, and potentially author-defined evidence requirements.

The app should store the user's own work as evidence: repos, notebooks, demos, screenshots, evaluation tables, reflections, and project summaries. Course completion can be supporting evidence, but public capability claims should still be backed by user-created artifacts.

## Target Capability

By the end of the track, the learner can build, evaluate, improve, and deploy LLM-powered applications that use modern AI engineering techniques: model APIs, local/open-source models, tool calling, multimodal interfaces, RAG, model evaluation, fine-tuning, and agentic workflows.

## Claim Strengths

- Seen: watched/read material about the topic.
- Practiced: completed a guided exercise or partial implementation.
- Demonstrated: built a working artifact that applies the capability.
- Repeated: demonstrated the capability in multiple contexts.
- Verified: reviewed by another person, evaluator, benchmark, or formal assessment.

For public sharing, default to "Demonstrated" or stronger.

## Tree Overview

Suggested branch order:

1. AI Development Setup
2. LLM API Product Building
3. Multi-Model and Local Model Operation
4. AI App Interfaces and Streaming UX
5. Tool Calling and Workflow Automation
6. Open-Source Model Inference
7. Model Selection and Evaluation
8. Retrieval-Augmented Generation
9. Data Pipelines and Fine-Tuning
10. QLoRA and Open-Source Fine-Tuning
11. Deployment, Ensembles, and Agents

## Course-Aligned Application Projects

The course's strongest application pattern is a sequence of buildable projects. These should become milestone nodes or boss quests in the app, with proof based on artifacts and outcomes. In an authorized version, these projects can link directly to the relevant course sections or lectures as recommended material.

### Project 1: First LLM Product

Application shape:

- Build a web/content summarizer.
- Extend the pattern into a generated business artifact, such as a brochure, product tutorial, blog draft, or email.
- Experiment with prompt structure, examples, model choice, and output format.
- Build a personal/domain tutor that explains technical questions in a preferred style.

Evidence to capture:

- Working notebook or script.
- At least three test inputs and generated outputs.
- Prompt iteration notes.
- Comparison between at least two models or prompt variants.
- Final generated artifact.

Capability unlocked:

- Beginner AI Product Builder.

### Project 2: Tool-Calling Customer Assistant

Application shape:

- Build a customer-support style assistant for a concrete domain.
- Give it a clear system role, tone, and answer policy.
- Add tool calling for facts or actions, such as retrieving prices or writing a booking record.
- Optionally back tools with SQLite or another structured store.
- Wrap the workflow in a lightweight UI.

Evidence to capture:

- Tool/function schema.
- Tool implementation.
- Logs showing successful and failed tool calls.
- Database read/write proof if applicable.
- Example conversations showing when the assistant uses tools.
- Guardrail notes for unknown, invalid, or risky requests.

Capability unlocked:

- Tool-Calling AI App Builder.

### Project 3: Multimodal Assistant

Application shape:

- Extend a text assistant with image, speech, audio, or another modality.
- Combine multiple model calls in one user-facing workflow.
- Show outputs in a usable interface.

Evidence to capture:

- UI screenshot or demo.
- Sample generated image/audio or interpreted media.
- Model call chain description.
- Latency or cost notes for the multimodal steps.
- At least two successful end-to-end runs.

Capability unlocked:

- Multimodal AI App Builder.

### Project 4: Open-Source Automation

Application shape:

- Use open-source models and Hugging Face-style tooling for practical inference tasks.
- Build a meeting-minutes workflow from audio.
- Build a synthetic data generator for a chosen business or personal domain.

Evidence to capture:

- Notebook or script running open-source inference.
- Input/output examples for at least three task types.
- Synthetic dataset sample and schema.
- Notes on model limits, GPU/runtime constraints, and output quality.

Capability unlocked:

- Open-Source AI Workflow Builder.

### Project 5: Model Showdown

Application shape:

- Build a repeatable comparison across models.
- Use a simple game, reasoning task, code-generation task, or business task as the benchmark.
- Include executable validation where possible.
- Compare quality, speed, cost, and reliability.

Evidence to capture:

- Task suite.
- Results table or leaderboard.
- Scoring method.
- Model outputs.
- Runnable tests or timing results.
- Recommendation memo explaining which model to use and why.

Capability unlocked:

- AI Model Evaluation Engineer.

### Project 6: RAG Knowledge Worker

Application shape:

- Build a retrieval-augmented assistant over a real or realistic knowledge base.
- Start with a simple retrieval baseline.
- Add vector search, chunking, embeddings, UI, and conversation history.
- Evaluate retrieval and answer quality.
- Iterate using chunking changes, prompt changes, query expansion, re-ranking, hierarchical retrieval, or other advanced techniques.

Evidence to capture:

- Document collection or synthetic equivalent.
- Ingestion/chunking code.
- Vector store or retrieval index.
- Golden questions/test set.
- Retrieval metrics or answer-quality evaluations.
- Before/after results showing at least one measured improvement.

Capability unlocked:

- RAG Engineer.

### Project 7: Price Prediction Fine-Tuning Capstone

Application shape:

- Build a system that predicts product prices from product descriptions.
- Curate and clean a dataset.
- Build baseline models before fine-tuning.
- Compare traditional ML, neural networks, hosted frontier models, and fine-tuned models.
- Treat fine-tuning as an experiment, not an assumed win.

Evidence to capture:

- Dataset card.
- Train/test split.
- Baseline model results.
- Fine-tuning job logs.
- Evaluation report comparing approaches.
- Honest conclusion about whether fine-tuning helped.

Capability unlocked:

- Fine-Tuning Practitioner.

### Project 8: Autonomous Deal-Finding Agent

Application shape:

- Deploy or run a multi-component AI workflow that finds, evaluates, and reports interesting deals.
- Combine structured outputs, RAG or fine-tuned models, tool calls, notification behavior, and a UI.
- Use an agent/planner layer only where it improves the workflow.

Evidence to capture:

- Running app or endpoint.
- Structured output schema and validation.
- Tool call logs.
- Notification or action proof.
- UI screenshot or demo.
- Evaluation against realistic deal examples.
- Cost/reliability notes.

Capability unlocked:

- AI Engineer Core Capstone.

## Branch 1: AI Development Setup

### ai-core.setup.environment

Name: AI Engineering Development Environment

Capability: Set up a local development environment for AI engineering work, including editor, dependency management, notebooks, API keys, and version control.

Evidence requirements:

- Create or clone a project repository.
- Configure a Python environment and dependency manager.
- Run a notebook or script successfully.
- Store API keys using environment variables or a secrets mechanism.
- Commit a working baseline project.

Unlock criteria:

- Demonstrated when the user can run a local AI engineering project end to end without manual setup ambiguity.

Shareable evidence:

- Repository screenshot or link.
- Environment setup notes.
- Successful script/notebook output.

### ai-core.setup.local-models

Name: Local LLM Runner

Capability: Run a local or open-source model and call it through a usable interface.

Evidence requirements:

- Install or access a local model runtime.
- Run at least one open-source model locally or in a managed notebook.
- Send prompts and inspect outputs.
- Compare local model behavior with one hosted frontier model.

Unlock criteria:

- Demonstrated when the user can run inference with a non-frontier model and explain its basic tradeoffs.

## Branch 2: LLM API Product Building

### ai-core.api.first-call

Name: LLM API Caller

Capability: Make a structured API call to an LLM provider and control behavior with system/user instructions.

Evidence requirements:

- Write code that calls at least one LLM API.
- Separate system/developer-style instructions from user input where supported.
- Handle response output in code.
- Document one failure mode or surprising behavior.

Unlock criteria:

- Demonstrated when the user can run a working API call from scratch and explain how the prompt structure affects output.

### ai-core.product.summarizer

Name: Web Content Summarizer Builder

Capability: Build an LLM-powered summarizer for website or document content.

Evidence requirements:

- Fetch or ingest external content.
- Extract usable text.
- Prompt an LLM to summarize the content.
- Return a concise result to the user.
- Handle at least one malformed, long, or low-quality input.

Unlock criteria:

- Demonstrated when the summarizer works on at least three different sources and produces useful summaries.

### ai-core.product.brochure-generator

Name: Business Document Generator

Capability: Build a small app that turns structured or semi-structured business input into a polished generated document.

Evidence requirements:

- Collect input data from at least one source.
- Use structured prompting or JSON-like instructions.
- Chain multiple model calls or processing steps.
- Stream or progressively display results where useful.
- Produce a final artifact such as a brochure, brief, or report.

Unlock criteria:

- Demonstrated when the app generates a usable artifact from real or realistic source material.

### ai-core.product.tutor

Name: Domain Tutor Prototype Builder

Capability: Build a simple AI tutor for a specific domain with an explicit teaching style and interaction loop.

Evidence requirements:

- Define the learner audience and learning objective.
- Create system instructions for tutoring behavior.
- Support at least one back-and-forth tutoring interaction.
- Include a way to check understanding.
- Document limitations or unsafe teaching behavior.

Unlock criteria:

- Demonstrated when the tutor can guide a learner through a small task and respond to mistakes.

## Branch 3: Multi-Model and Local Model Operation

### ai-core.models.provider-switching

Name: Multi-Provider LLM Operator

Capability: Call and compare multiple LLM providers through a common application interface.

Evidence requirements:

- Connect to at least two hosted providers.
- Optionally include one local or open-source model.
- Send the same task to multiple models.
- Record differences in quality, latency, cost, or reliability.

Unlock criteria:

- Demonstrated when the user can swap models intentionally and explain why one model fits a use case better than another.

### ai-core.models.reasoning-comparison

Name: Model Behavior Comparator

Capability: Compare model behavior on reasoning, coding, and business tasks using controlled prompts.

Evidence requirements:

- Define a small task set.
- Run the same tasks across multiple models.
- Capture outputs and observations.
- Identify at least two meaningful tradeoffs.

Unlock criteria:

- Demonstrated when the comparison leads to a justified model selection decision.

### ai-core.models.local-compatible-api

Name: OpenAI-Compatible Local Endpoint User

Capability: Use an OpenAI-compatible API surface to switch between hosted and local/open-source models.

Evidence requirements:

- Configure a local or third-party OpenAI-compatible endpoint.
- Run an existing app against that endpoint.
- Document compatibility issues.
- Compare output with a hosted provider.

Unlock criteria:

- Demonstrated when the same app can run against at least two compatible model backends.

## Branch 4: AI App Interfaces and Streaming UX

### ai-core.ui.gradio-basics

Name: AI App UI Builder

Capability: Build a simple web UI for an AI workflow without writing a full frontend.

Evidence requirements:

- Build an input/output UI.
- Connect it to an LLM call or model pipeline.
- Run it locally.
- Share or demo the app.

Unlock criteria:

- Demonstrated when a user can interact with the AI workflow through a working UI.

### ai-core.ui.streaming-chat

Name: Streaming Chatbot Builder

Capability: Build a chat interface that streams model output and preserves conversational context.

Evidence requirements:

- Implement a chat-style UI.
- Stream responses token-by-token or chunk-by-chunk.
- Maintain conversation state.
- Test at least one long or multi-turn conversation.

Unlock criteria:

- Demonstrated when the chatbot supports natural multi-turn interaction without waiting for full responses.

### ai-core.ui.multimodal-assistant

Name: Multimodal Assistant Builder

Capability: Build an app that combines text with another modality such as image generation, speech, audio, or vision.

Evidence requirements:

- Integrate at least one non-text model capability.
- Chain or coordinate it with text generation.
- Provide a usable UI.
- Save or display the produced artifact.

Unlock criteria:

- Demonstrated when the app creates or interprets a non-text artifact as part of a useful workflow.

## Branch 5: Tool Calling and Workflow Automation

### ai-core.tools.single-tool

Name: Single-Tool LLM Workflow Builder

Capability: Build an LLM workflow that calls an external function or tool to complete a task.

Evidence requirements:

- Define a tool/function schema.
- Let the model request tool use.
- Execute the tool safely.
- Return tool output back to the model or user.
- Log tool call inputs and outputs.

Unlock criteria:

- Demonstrated when the workflow uses a tool to answer or complete a task it could not perform from text alone.

### ai-core.tools.database-integration

Name: Database-Backed AI Assistant

Capability: Build an assistant that reads from or writes to a structured data store through controlled tool calls.

Evidence requirements:

- Connect to a small database or structured data source.
- Define at least two safe operations.
- Use model tool calling to select operations.
- Handle invalid or risky requests.

Unlock criteria:

- Demonstrated when the assistant can answer or act using database state while respecting guardrails.

### ai-core.tools.multi-tool

Name: Multi-Tool Workflow Orchestrator

Capability: Build an AI workflow that can choose among multiple tools and combine their results.

Evidence requirements:

- Define at least three tools.
- Route user requests to the appropriate tool calls.
- Handle multiple calls in one task.
- Produce a final response based on tool results.

Unlock criteria:

- Demonstrated when the assistant completes a task requiring more than one tool or step.

## Branch 6: Open-Source Model Inference

### ai-core.opensource.hf-inference

Name: Hugging Face Inference User

Capability: Run open-source model inference through common model, dataset, and pipeline tools.

Evidence requirements:

- Use a hosted notebook or local environment.
- Run at least three different model task types, such as sentiment, Q&A, NER, audio, image, or text generation.
- Record inputs and outputs.
- Identify practical limits such as speed, memory, or output quality.

Unlock criteria:

- Demonstrated when the user can choose and run an open-source model pipeline for a concrete task.

### ai-core.opensource.gpu-notebook

Name: Cloud GPU Notebook Operator

Capability: Use a cloud notebook with GPU acceleration to run models that do not fit comfortably on a local machine.

Evidence requirements:

- Configure a GPU runtime.
- Install required libraries.
- Run model inference on the GPU.
- Monitor runtime constraints or errors.

Unlock criteria:

- Demonstrated when the user successfully runs a GPU-backed model workflow and documents its constraints.

### ai-core.opensource.tokenizer-debugger

Name: Tokenization Inspector

Capability: Inspect how tokenizers transform text and use that knowledge to debug prompts, context limits, and model behavior.

Evidence requirements:

- Encode and decode sample text with at least two tokenizers.
- Compare token counts for different inputs.
- Identify one prompt or context issue caused by tokenization.
- Adjust a prompt or chunking strategy based on token behavior.

Unlock criteria:

- Demonstrated when tokenization analysis changes an implementation decision.

### ai-core.opensource.meeting-minutes

Name: Audio-to-Minutes Workflow Builder

Capability: Build a workflow that turns an audio recording into structured meeting notes using speech recognition and an LLM or open-source model.

Evidence requirements:

- Provide or record an audio sample.
- Transcribe the audio.
- Summarize the transcript into structured minutes.
- Extract at least two useful fields, such as decisions, action items, owners, risks, or follow-ups.
- Review and correct at least one model error.

Unlock criteria:

- Demonstrated when the workflow produces usable meeting notes from real or realistic audio.

### ai-core.opensource.synthetic-data

Name: Synthetic Data Generator Builder

Capability: Build a generator that creates realistic structured or semi-structured data for a chosen use case.

Evidence requirements:

- Define the target data schema or document format.
- Generate a dataset with at least 25 examples.
- Validate basic structure and quality.
- Identify at least three failure modes, such as duplicates, unrealistic values, missing fields, or privacy risks.
- Use the generated data in a downstream prototype, test, or evaluation.

Unlock criteria:

- Demonstrated when the generated data is structured, reusable, and good enough to support another workflow.

### ai-core.opensource.low-level-transformers

Name: Transformer Model Inspector

Capability: Inspect open-source transformer model components enough to reason about architecture, embeddings, quantization, and inference flow.

Evidence requirements:

- Load an open-source model with a low-level API.
- Inspect model configuration or architecture.
- Run inference under at least one quantization setting.
- Explain one practical engineering tradeoff.

Unlock criteria:

- Demonstrated when the user can connect model internals to a real performance or memory decision.

## Branch 7: Model Selection and Evaluation

### ai-core.eval.benchmark-reader

Name: Benchmark-Literate Model Selector

Capability: Use public benchmarks and leaderboards without over-trusting them.

Evidence requirements:

- Compare at least three models using public benchmark or leaderboard data.
- Identify risks such as contamination, overfitting, or mismatch with the user's task.
- Write a short selection rationale.

Unlock criteria:

- Demonstrated when the user chooses a model using both benchmark data and task-specific judgment.

### ai-core.eval.custom-leaderboard

Name: Custom Model Leaderboard Builder

Capability: Build a small benchmark or leaderboard for a specific task.

Evidence requirements:

- Define a task and scoring method.
- Run multiple models against the same test set.
- Store results in a table or UI.
- Rank models and explain limitations.

Unlock criteria:

- Demonstrated when the leaderboard produces a repeatable comparison that informs model choice.

### ai-core.eval.codegen-comparison

Name: Code Generation Evaluator

Capability: Evaluate LLMs for code generation, translation, or optimization tasks using runnable outputs.

Evidence requirements:

- Define at least two coding tasks.
- Generate solutions with multiple models.
- Run or test the outputs.
- Compare correctness, speed, maintainability, and cost.

Unlock criteria:

- Demonstrated when the user can defend a model choice using executable results.

### ai-core.eval.business-outcomes

Name: Business-Oriented AI Evaluator

Capability: Evaluate AI systems against practical business outcomes rather than only technical metrics.

Evidence requirements:

- Define a business-oriented success metric.
- Compare at least two approaches.
- Identify tradeoffs among cost, latency, quality, and reliability.
- Recommend one approach for a specific scenario.

Unlock criteria:

- Demonstrated when the evaluation leads to a realistic adoption or implementation recommendation.

## Branch 8: Retrieval-Augmented Generation

### ai-core.rag.simple

Name: Simple RAG Builder

Capability: Build a basic retrieval-augmented assistant that retrieves context and uses it to answer questions.

Evidence requirements:

- Create a small knowledge source.
- Implement lookup or retrieval.
- Inject retrieved context into an LLM prompt.
- Show improved answers compared with no retrieval.

Unlock criteria:

- Demonstrated when the system answers questions grounded in supplied context.

### ai-core.rag.vector-store

Name: Vector Store Builder

Capability: Create and query a vector store for semantic retrieval.

Evidence requirements:

- Chunk documents.
- Generate embeddings.
- Store embeddings in a vector database or local index.
- Retrieve relevant chunks for test queries.
- Inspect at least one bad retrieval result.

Unlock criteria:

- Demonstrated when vector retrieval produces useful context for a set of representative questions.

### ai-core.rag.production-pipeline

Name: Production RAG Pipeline Builder

Capability: Build a modular RAG pipeline with ingestion, retrieval, generation, and UI layers.

Evidence requirements:

- Separate ingestion, retrieval, generation, and app interface modules.
- Build a small UI or API around the pipeline.
- Support conversation history if relevant.
- Debug at least one chunking or context issue.

Unlock criteria:

- Demonstrated when the pipeline can be maintained, tested, and used through an interface.

### ai-core.rag.evaluator

Name: RAG Evaluation Engineer

Capability: Evaluate retrieval and answer quality using test data and metrics.

Evidence requirements:

- Create or curate a small golden dataset.
- Measure retrieval quality with at least one ranking metric.
- Use structured evaluation or LLM-as-judge for answer quality.
- Track results across at least two RAG variants.

Unlock criteria:

- Demonstrated when evaluation results identify a concrete RAG improvement.

### ai-core.rag.advanced

Name: Advanced RAG Optimizer

Capability: Improve RAG performance using chunking, query rewriting, query expansion, re-ranking, or graph-style retrieval.

Evidence requirements:

- Implement at least two advanced RAG techniques.
- Compare before/after results.
- Report quality, latency, and complexity tradeoffs.
- Choose an approach for a specific use case.

Unlock criteria:

- Demonstrated when the optimized system measurably improves over the baseline.

## Branch 9: Data Pipelines and Fine-Tuning

### ai-core.data.dataset-curator

Name: Fine-Tuning Dataset Curator

Capability: Build and clean a dataset suitable for model training or evaluation.

Evidence requirements:

- Identify a data source.
- Clean, deduplicate, and inspect distribution.
- Create train/test or evaluation splits.
- Document data quality risks.

Unlock criteria:

- Demonstrated when the dataset is usable for a baseline, fine-tune, or evaluation workflow.

### ai-core.data.batch-processor

Name: LLM Batch Processing Operator

Capability: Run large batches of LLM requests for preprocessing, labeling, enrichment, or transformation.

Evidence requirements:

- Prepare JSONL or equivalent batch inputs.
- Run a batch processing job.
- Validate outputs.
- Estimate cost and failure rate.

Unlock criteria:

- Demonstrated when the user successfully processes a meaningful batch and handles output quality.

### ai-core.ml.baseline-builder

Name: Baseline Model Builder

Capability: Build traditional ML baselines before applying LLMs or fine-tuning.

Evidence requirements:

- Build at least two simple baselines.
- Include one non-LLM ML approach where appropriate.
- Measure performance.
- Use the baseline to judge whether a more complex model is worthwhile.

Unlock criteria:

- Demonstrated when a baseline changes the user's modeling strategy.

### ai-core.ml.neural-network-builder

Name: Neural Network Baseline Builder

Capability: Build and compare a small neural network against traditional models and LLM-based approaches.

Evidence requirements:

- Implement a neural network training loop or use a framework.
- Track training and validation performance.
- Compare with at least one baseline.
- Explain overfitting or underfitting behavior.

Unlock criteria:

- Demonstrated when the neural network is evaluated honestly against alternatives.

### ai-core.finetune.frontier

Name: Frontier Model Fine-Tuner

Capability: Fine-tune a hosted frontier model and evaluate whether the result improved the target task.

Evidence requirements:

- Prepare a fine-tuning dataset.
- Launch a fine-tuning job.
- Monitor job status and training output.
- Compare fine-tuned results with the base model.
- Document whether fine-tuning helped or hurt.

Unlock criteria:

- Demonstrated when the user can fine-tune and evaluate the result without assuming improvement.

## Branch 10: QLoRA and Open-Source Fine-Tuning

### ai-core.qlora.conceptual

Name: LoRA/QLoRA Practitioner

Capability: Explain and apply the practical role of adapters, low-rank updates, and quantization in open-source fine-tuning.

Evidence requirements:

- Configure a LoRA or QLoRA setup.
- Identify key hyperparameters.
- Estimate training memory or parameter impact.
- Explain why adapters are used.

Unlock criteria:

- Demonstrated when the user configures a fine-tuning run with intentional hyperparameter choices.

### ai-core.qlora.data-prep

Name: Open-Source Fine-Tuning Data Preparer

Capability: Prepare training data for open-source instruction or task fine-tuning under token and format constraints.

Evidence requirements:

- Format examples for the target model.
- Check token lengths.
- Filter or transform problematic rows.
- Test base model behavior before training.

Unlock criteria:

- Demonstrated when the prepared data runs through a training pipeline without preventable formatting issues.

### ai-core.qlora.training-runner

Name: QLoRA Training Runner

Capability: Run an open-source fine-tuning job and monitor training behavior.

Evidence requirements:

- Load a base model with quantization where appropriate.
- Configure trainer, adapters, and logging.
- Run a training job.
- Monitor loss and training metrics.
- Save or select a checkpoint.

Unlock criteria:

- Demonstrated when the user completes a training run and can explain the observed training curve.

### ai-core.qlora.model-evaluator

Name: Fine-Tuned Model Evaluator

Capability: Compare a fine-tuned open-source model with baseline, hosted, or frontier alternatives.

Evidence requirements:

- Run inference with the fine-tuned model.
- Compare against at least one base model and one strong external model.
- Use task-relevant metrics or test cases.
- Identify where the fine-tuned model wins or fails.

Unlock criteria:

- Demonstrated when the user can make a credible claim about fine-tuning value.

## Branch 11: Deployment, Ensembles, and Agents

### ai-core.deploy.serverless-model

Name: Serverless AI Deployment Operator

Capability: Deploy an AI model or workflow to a cloud/serverless environment with managed secrets and persistent storage where needed.

Evidence requirements:

- Configure a cloud execution environment.
- Store secrets safely.
- Deploy at least one model or AI workflow.
- Call the deployed endpoint or job remotely.
- Document cost, latency, or reliability observations.

Unlock criteria:

- Demonstrated when the deployed workflow can be invoked outside the local development environment.

### ai-core.ensemble.hybrid-system

Name: Hybrid AI System Builder

Capability: Combine multiple approaches such as RAG, neural networks, fine-tuned models, and hosted LLMs into one task-specific system.

Evidence requirements:

- Implement at least two model/system components.
- Define routing, comparison, or aggregation logic.
- Evaluate the hybrid system against individual components.
- Explain why the combination is useful.

Unlock criteria:

- Demonstrated when the ensemble outperforms or improves reliability over a simpler baseline.

### ai-core.structured-outputs

Name: Structured Output Engineer

Capability: Use schema-constrained outputs to make LLM systems produce reliable structured data.

Evidence requirements:

- Define a schema.
- Generate structured model output.
- Validate it with code.
- Handle invalid or partial outputs.
- Use structured output in a downstream action.

Unlock criteria:

- Demonstrated when structured output powers a reliable workflow step.

### ai-core.agents.planner

Name: Planner Agent Builder

Capability: Build an agent that plans steps, selects tools, executes actions, and reports results.

Evidence requirements:

- Define available tools and constraints.
- Implement a planning or orchestration loop.
- Run a task requiring multiple steps.
- Log decisions and tool calls.
- Add at least one guardrail or stop condition.

Unlock criteria:

- Demonstrated when the agent completes a multi-step task without hardcoding the exact path.

### ai-core.agents.multi-agent

Name: Multi-Agent System Builder

Capability: Build a workflow where multiple agents or model roles collaborate on a task.

Evidence requirements:

- Define at least two agent roles.
- Pass outputs between agents.
- Coordinate tool use or review.
- Evaluate the final result against a single-agent baseline.

Unlock criteria:

- Demonstrated when multi-agent coordination improves the result or handles a task that a single role struggles with.

## Boss Quests

### boss.ai-core.first-product

Name: Ship Your First LLM Product

Goal: Build and share a small LLM-powered product that solves a recognizable user problem.

Required capabilities:

- LLM API Caller
- AI App UI Builder
- Business Document Generator or Web Content Summarizer Builder

Evidence:

- Working demo.
- Repository or notebook.
- Short product explanation.
- Reflection on model choice, prompting, and failure modes.

Unlocks:

- Beginner AI Product Builder

### boss.ai-core.tool-assistant

Name: Build a Tool-Using Assistant

Goal: Build an assistant that uses tools to complete a realistic workflow.

Required capabilities:

- Single-Tool LLM Workflow Builder
- Database-Backed AI Assistant or Multi-Tool Workflow Orchestrator
- Streaming Chatbot Builder or AI App UI Builder

Evidence:

- Working assistant.
- Tool schema/code.
- Logs of at least three successful tool calls.
- Notes on safety and invalid requests.

Unlocks:

- Tool-Calling AI App Builder

### boss.ai-core.rag-knowledge-worker

Name: Build a RAG Knowledge Worker

Goal: Build a knowledge assistant over a real or realistic document collection.

Required capabilities:

- Simple RAG Builder
- Vector Store Builder
- Production RAG Pipeline Builder
- RAG Evaluation Engineer

Evidence:

- Ingestion pipeline.
- Vector store.
- UI or API.
- Golden test set.
- Evaluation report showing at least one iteration.

Unlocks:

- RAG Engineer

### boss.ai-core.model-showdown

Name: Run a Model Showdown

Goal: Build a repeatable evaluation comparing models for a specific task.

Required capabilities:

- Multi-Provider LLM Operator
- Custom Model Leaderboard Builder
- Business-Oriented AI Evaluator

Evidence:

- Task suite.
- Results table.
- Cost/latency notes.
- Recommendation memo.

Unlocks:

- AI Model Evaluation Engineer

### boss.ai-core.finetune-challenge

Name: Fine-Tune and Defend the Result

Goal: Fine-tune a model and determine whether the fine-tune was worth it.

Required capabilities:

- Fine-Tuning Dataset Curator
- Baseline Model Builder
- Frontier Model Fine-Tuner or QLoRA Training Runner
- Fine-Tuned Model Evaluator

Evidence:

- Dataset card.
- Training run logs.
- Baseline comparison.
- Evaluation report.
- Honest conclusion about improvement, regression, or no meaningful gain.

Unlocks:

- Fine-Tuning Practitioner

### boss.ai-core.autonomous-agent

Name: Deploy an Agentic AI Workflow

Goal: Build and deploy an agentic workflow that plans, calls tools, produces structured outputs, and can be invoked outside the local machine.

Required capabilities:

- Serverless AI Deployment Operator
- Structured Output Engineer
- Planner Agent Builder
- Hybrid AI System Builder or Multi-Agent System Builder

Evidence:

- Deployed endpoint or runnable cloud job.
- Tool call logs.
- Structured output validation.
- Evaluation against at least five realistic tasks.
- Cost and reliability notes.

Unlocks:

- AI Engineer Core Capstone

## Shareable Badges

### Beginner AI Product Builder

Claim: Built and shared a working LLM-powered product prototype.

Suggested proof summary:

- Number of working prototypes.
- Model/API used.
- UI/demo link.
- Evidence of iteration or debugging.

### Tool-Calling AI App Builder

Claim: Built an AI assistant that safely calls external tools or data sources.

Suggested proof summary:

- Number of tools integrated.
- Example successful tool calls.
- Guardrails or error handling.
- Demo or repository.

### Multimodal AI App Builder

Claim: Built an AI assistant that combines text with image, audio, speech, or another modality.

Suggested proof summary:

- Modalities integrated.
- Number of model calls in the workflow.
- Sample generated or interpreted media.
- Demo or UI screenshot.

### Open-Source AI Workflow Builder

Claim: Built a useful workflow using open-source models or model tooling.

Suggested proof summary:

- Models or pipelines used.
- Task types completed.
- Runtime/GPU notes.
- Output samples or generated dataset.

### RAG Engineer

Claim: Built and evaluated a retrieval-augmented generation system.

Suggested proof summary:

- Documents ingested.
- Retrieval method.
- Evaluation metric.
- Improvement over baseline.

### AI Model Evaluation Engineer

Claim: Compared models with a repeatable task-specific evaluation.

Suggested proof summary:

- Models compared.
- Task suite size.
- Metrics used.
- Selection recommendation.

### Fine-Tuning Practitioner

Claim: Prepared data, ran a fine-tuning job, and evaluated whether it improved the task.

Suggested proof summary:

- Dataset size.
- Fine-tuning method.
- Baselines compared.
- Result conclusion.

### AI Engineer Core Capstone

Claim: Built, evaluated, and deployed a multi-component AI engineering system.

Suggested proof summary:

- Components included.
- Deployment target.
- Evaluation results.
- Reliability/cost notes.

## Track Visualization Notes

The tree should not be a flat checklist. It should show capability dependencies.

Recommended layout:

- Foundation trunk: setup, API calls, model basics.
- Product branch: summarizer, document generator, tutor, UI, streaming.
- Tool branch: tool calling, database integration, multi-tool workflows.
- Open-source branch: Hugging Face inference, tokenizers, GPU notebooks, model internals.
- Evaluation branch: leaderboards, custom benchmarks, code generation, business outcomes.
- RAG branch: simple RAG, vector stores, production pipeline, evals, advanced optimization.
- Fine-tuning branch: datasets, baselines, hosted fine-tuning, QLoRA, model comparison.
- Agent/deployment crown: serverless deployment, structured outputs, ensembles, planner agents, multi-agent systems.

Boss quests should appear as larger milestone nodes that collect evidence from multiple branches.

## MVP Simplification

For an initial app release, this full tree can be reduced to a smaller starter pack:

1. Make an LLM API call.
2. Build a summarizer.
3. Build a simple AI UI.
4. Add tool calling.
5. Build a synthetic data generator or audio-to-minutes workflow.
6. Build a simple RAG assistant.
7. Compare two models.
8. Share one proof card.

This gives the user an achievable application-first path without requiring the app team to maintain a fully authoritative AI engineering curriculum.
