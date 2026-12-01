import Foundation

/// 与 provider 无关的统一流式事件。
public enum ModelStreamEvent {
    // MARK: 文本
    /// 正文增量
    case textDelta(String)

    // MARK: 推理
    /// 推理过程增量（reasoning_content / reasoning / 智谱 <think> 内）
    case reasoningDelta(String)

    // MARK: 工具调用（流式）
    /// 某个 tool_call 首次出现（含 index / id / name）
    case toolCallStart(index: Int, id: String?, name: String?)
    /// 某个 tool_call 的参数增量
    case toolCallArgumentsDelta(index: Int, delta: String)

    // MARK: 多模态
    /// 音频增量数据（如 QWEN 的 base64 PCM）
    case audioDelta(Data)
    /// 生成的图片
    case image([Data])

    // MARK: 控制 / 状态
    /// 本轮结束及其 finish_reason（"stop" / "tool_calls" / ...）
    case finished(reason: String?)
    /// 本轮请求中供应商已返回的累计 token 计数。
    case usage(ModelTokenUsage)
    /// 运行状态（"等待模型响应" 等，映射到 StreamData.operationalState）
    case operationalState(String)
    /// 运行描述（工具参数预览等，映射到 StreamData.operationalDescription）
    case operationalDescription(String)
    /// 错误信息
    case error(String)
}
