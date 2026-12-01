"""Generate Hanlin's bundled capability catalog from a models.dev/api.json snapshot."""
import argparse
import json
import time
from pathlib import Path

PROVIDERS = {
    "openai": "OPENAI", "anthropic": "ANTHROPIC", "google": "GOOGLE",
    "deepseek": "DEEPSEEK", "xai": "XAI", "alibaba": "QWEN", "moonshotai-cn": "KIMI",
    "openrouter": "OPENROUTER", "zhipuai": "ZHIPUAI", "minimax": "MINIMAX",
    "siliconflow-cn": "SILICONCLOUD", "volcengine": "DOUBAO", "modelscope": "MODELSCOPE",
    "stepfun": "STEP", "xiaomi": "MIMO", "longcat": "LONGCAT", "302ai": "AI302",
    "aihubmix": "AIHUBMIX", "poe": "POE", "perplexity": "PERPLEXITY",
}
# Dedicated text-to-speech endpoints documented by their respective providers.
# https://developers.openai.com/api/docs/guides/text-to-speech
# https://api-docs.siliconflow.cn/docs/api/audio-speech-post
# https://ai.google.dev/gemini-api/docs/speech-generation
SPEECH_MODELS = {
    "OPENAI": ["tts-1", "tts-1-hd", "gpt-4o-mini-tts"],
    "SILICONCLOUD": ["FunAudioLLM/CosyVoice2-0.5B"],
    "GOOGLE": ["gemini-3.8-flash-tts"],
}
output = Path(__file__).resolve().parents[2] / "Packages/HanlinKit/Sources/HLModels/Resources/catalog.json"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("snapshot", type=Path)
parser.add_argument("--output", type=Path, default=output)
parser.add_argument("--revision", type=int, help="release time as Unix seconds (defaults to now)")
args = parser.parse_args()
revision = args.revision if args.revision is not None else int(time.time())
if revision <= 0:
    parser.error("--revision must be positive")
source = json.loads(args.snapshot.read_text())
providers = {}
for provider, company in PROVIDERS.items():
    models = {}
    for key, row in sorted(source[provider]["models"].items()):
        inputs = row["modalities"]["input"]
        outputs = row["modalities"]["output"]
        models[key] = {
            "temperature": row.get("temperature"), "inputs": inputs, "outputs": outputs, "tools": row["tool_call"],
            "reasoning": row["reasoning"], "reasoningOptions": bool(row.get("reasoning_options")),
        }
        spec = models[key]
        spec["name"] = row.get("name", key)
        limit = row.get("limit", {})
        for source_key, target in [("context", "contextWindow"), ("output", "maxOutput")]:
            if limit.get(source_key, 0) > 0:
                spec[target] = limit[source_key]
        cost = {k: v for k, v in row.get("cost", {}).items()
                if k in {"input", "output", "cache_read", "cache_write"} and isinstance(v, (int, float))}
        if cost:
            spec["cost"] = cost
        for option in row.get("reasoning_options", []):
            if option.get("type") == "effort":
                spec["efforts"] = option["values"]
        # Pre-o1 Chat models use the system role. Match family boundaries so GPT-4.1 is unaffected.
        if company == "OPENAI" and (key == "gpt-4" or key.startswith(("gpt-3.5-", "gpt-4-", "gpt-4o"))):
            models[key]["compat"] = {"systemRole": "system"}
    providers[company] = models
for company, ids in SPEECH_MODELS.items():
    for model in ids:
        providers[company][model] = {
            "inputs": ["text"], "outputs": ["audio"], "tools": False, "reasoning": False,
            "reasoningOptions": False, "dedicatedSpeech": True,
        }
args.output.write_text(json.dumps({"minClientVersion": 1, "revision": revision, "providers": providers},
                             ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n")
