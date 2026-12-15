extends "res://modules/startup_main_menu/loading/presentation.gd"
## Existing screen, photos, music and progress bar. No synthetic completed work.
var _report_tick := 0
var _phase_message := ""
var _finishing := false

func begin() -> bool:
    _finishing = false
    _report_tick = Time.get_ticks_msec()
    return super.begin()

func update_progress(completed: float,total: float,message: String) -> void:
    super.update_progress(completed,total,message)
    _report_tick = Time.get_ticks_msec()
    _phase_message = message
    if _active and not _failed and not _preview:
        # The label follows the smoothed bar, not the next abrupt target.
        _percent.text = "Готовность этапов — %d%%" % floori(_bar.value)

func _process(delta: float) -> void:
    super._process(delta)
    if not _active or _failed or _preview or _finishing: return
    var busy: bool = not _measured or Time.get_ticks_msec()-_report_tick>900
    _bar.indeterminate = busy
    var dots: String = ".".repeat(1+posmod(floori(float(Time.get_ticks_msec())/350.0),3))
    _percent.text = ("Готовность этапов — %d%%" % floori(_bar.value)) if _measured else "Подготовка ресурсов"
    if busy:
        _percent.text += " · выполняется"+dots
    _status.text = _phase_message

func finish() -> void:
    # Called only by the host after resources, safe spawn and controls are ready.
    _finishing = true
    _measured = false
    _bar.indeterminate = false
    var completion := create_tween()
    completion.tween_method(_completion_progress,float(_bar.value),100.0,0.35)
    await completion.finished
    await super.finish()

func _completion_progress(value: float) -> void:
    _bar.value = value
    _percent.text = "Готовность игрового мира — %d%%" % floori(value)
