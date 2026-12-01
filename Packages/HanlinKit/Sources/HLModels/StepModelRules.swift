/// Reasoning controls advertised for the public StepFun API.
public enum StepModelRules {
    case threeLevels, twoLevels, baseFlash

    public init?(company: String, model: String) {
        guard company.uppercased() == "STEP" else { return nil }
        switch model {
        case "step-5-preview", "step-3.7-flash": self = .threeLevels
        case "step-3.5-flash-2603": self = .twoLevels
        case "step-3.5-flash": self = .baseFlash
        default: return nil
        }
    }

    public var levels: [Int] {
        switch self {
        case .threeLevels: [0, 1, 2, 3]
        case .twoLevels: [0, 1, 3]
        case .baseFlash: []
        }
    }

    public func effort(_ level: Int) -> String? {
        guard level > 0, levels.contains(level) else { return nil }
        return ["low", "medium", "high"][level - 1]
    }
}

public enum RetiredModelIDs {
    public static let byCompany: [String: Set<String>] = [
        "KIMI": KimiModelRules.retiredChinaIDs,
        "MINIMAX": MiniMaxModelRules.retiredPayAsYouGo,
        "MIMO": ["mimo-v2-flash", "mimo-v2-pro", "mimo-v2-omni", "mimo-v2-tts", "mimo-v2.5", "mimo-v2.5-pro"],
        "SILICONCLOUD": [
            "Wan-AI/Wan2.2-T2V-A14B", "Wan-AI/Wan2.2-I2V-A14B", "Pro/zai-org/GLM-5.1",
            "Qwen/Qwen3-Coder-30B-A3B-Instruct", "tencent/Hunyuan-A13B-Instruct", "inclusionAI/Ling-mini-2.0",
            "Qwen/Qwen3-VL-30B-A3B-Thinking", "stepfun-ai/Step-3.5-Flash", "zai-org/GLM-4.5V",
            "Qwen/Qwen3.5-122B-A10B", "baidu/ERNIE-Image-Turbo", "nex-agi/Nex-N2-Pro",
            "Qwen/Qwen3.5-397B-A17B", "MiniMaxAI/MiniMax-M2.5", "Pro/MiniMaxAI/MiniMax-M2.5"
        ],
        "STEP": [
            "step-1-8k", "step-1-32k", "step-1v-8k", "step-1v-32k", "step-2-mini",
            "step-1o-vision-32k", "step-2-16k", "step-3", "step-1x-medium",
            "step-2x-large", "step-image-edit-2", "step-1x-edit"
        ]
    ]

    public static func contains(company: String?, model: String) -> Bool {
        guard let company else { return false }
        return byCompany[company.uppercased()]?.contains(model) == true
    }
}
