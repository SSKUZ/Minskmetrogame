extends "res://modules/startup_main_menu/startup_main_menu.gd"
## Android-only composition. The approved independent menu source stays intact.
func _layout() -> void:
    super._layout()
    if not is_instance_valid(_root): return
    var size_px := Vector2(DisplayServer.window_get_size())
    var safe := DisplayServer.get_display_safe_area()
    var window_origin := DisplayServer.window_get_position()
    var inset := Vector4.ZERO
    if size_px.x > 0 and size_px.y > 0 and safe.size.x > 0 and safe.size.y > 0:
        var ratio := get_viewport().get_visible_rect().size / size_px / _root.scale
        var local_start := Vector2(safe.position-window_origin).clamp(Vector2.ZERO,size_px)
        var local_end := Vector2(safe.end-window_origin).clamp(Vector2.ZERO,size_px)
        inset = Vector4(local_start.x*ratio.x,local_start.y*ratio.y,(size_px.x-local_end.x)*ratio.x,(size_px.y-local_end.y)*ratio.y)
    # Background/root cover the whole viewport. Only content avoids cutouts.
    _host.offset_left = 36 + inset.x
    _host.offset_right = -36 - inset.z
    _host.offset_top = 114 + inset.y
    _host.offset_bottom = -46 - inset.w
    _brand.position += Vector2(inset.x,inset.y)
    _back.position.x = maxf(_back.position.x,inset.x+12)
    _back.position.y -= inset.w
    _settings_button.position.y -= inset.w
    _about_button.position.y -= inset.w

func _request_launch() -> void:
    var selected: Dictionary = get_selection()
    var mode: String = str(selected.get("mode",""))
    var place: String = str(selected.get("place_id",""))
    if (mode=="passenger" and place in ["malinovka","petrovshchina","mihalovo","grushevka","institut_kultury","ploshchad_lenina","oktyabrskaya","ploshchad_pobedy"]) or (mode=="driver" and place in ["malinovka","depot_malinovka"]):
        super._request_launch()
        return
    var body := _open_dialog("ПОДКЛЮЧЁННЫЙ УЧАСТОК")
    var message := Label.new()
    message.text = "Подключены: Машинист → Депо Малиновка; Пассажир → Малиновка, Петровщина, Михалово, Грушевка, Институт культуры, Площадь Ленина, Октябрьская, Площадь Победы. Остальные карточки сохранены для следующих этапов."
    message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    body.add_child(message)
