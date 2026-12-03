@tool
class_name ShieldStepResult
extends RefCounted

## 工具链与导出管线步骤的统一结果值对象，承载执行状态、退出码、标准输出与失败原因。


#region 执行结果字段

## 标记当前步骤是否执行成功。
var ok: bool = false

## 外部子进程退出码，非子进程步骤失败时为 -1。
var exit_code: int = 0

## 捕获的标准输出汇总文本。
var stdout_text: String = ""

## 失败时向上游冒泡的诊断原因说明。
var error_message: String = ""

#endregion


#region 结果工厂方法

## 构造执行成功的结果对象，并附带可选标准输出文本。
static func success(stdout: String = "") -> ShieldStepResult:
	var res: ShieldStepResult = ShieldStepResult.new()
	res.ok = true
	res.exit_code = 0
	res.stdout_text = stdout.strip_edges()
	res.error_message = ""
	return res


## 构造执行失败的结果对象，记录错误说明、退出码与子进程输出文本。
static func failure(reason: String, code: int = -1, stdout: String = "") -> ShieldStepResult:
	var res: ShieldStepResult = ShieldStepResult.new()
	res.ok = false
	res.exit_code = code
	res.stdout_text = stdout.strip_edges()
	res.error_message = reason.strip_edges()
	return res

#endregion
