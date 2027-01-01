# Asks for one line of text. Unlike the pages, this small window takes the keyboard.
# done(text) runs on OK or Enter. Escape and the close button drop the text.
var askText = func(title, label, text, position, done) {
	var win = canvas.Window.new([300, 118], "dialog", "followme-ask");
	win.setTitle(title);
	win.setPosition(position[0], position[1]);
	var display = win.createCanvas();
	display.set("background", VehiclePage._bg).setInt("size[0]", 600).setInt("size[1]", 236)
		.setInt("view[0]", 300).setInt("view[1]", 118).setBool("mipmapping", 1);
	styleVehicleWindow(win);
	var root = display.createGroup();
	var open = 1;
	var finish = func(answer) {
		if (!open) return;
		open = 0;
		win.del();
		if (answer != nil and answer != "") done(answer);
	};
	win.onClose = func finish(nil);
	VehiclePage._label(root, 16, 16, label, 13, VehiclePage._muted);
	var input = canvas.gui.widgets.LineEdit.new(root, canvas.style, {});
	input.setText(text);
	input.setGeometry([14, 30, 272, 28]);
	var ok = func finish(string.trim(input.text()));
	input.listen("editing-finished", ok);
	display.addEventListener("keydown", func(e) { if (e.key == "Escape" or e.key == "Esc") finish(nil); });
	call(VehiclePage._smallButton, [root, 16, 72, 130, 32, "ask-cancel", func finish(nil)], VehiclePage)
		.configure(VehiclePage._t("取消", "Cancel"), 1, "plain");
	call(VehiclePage._smallButton, [root, 154, 72, 130, 32, "ask-ok", ok], VehiclePage)
		.configure(VehiclePage._t("确定", "OK"), 1);
	input.setFocus();
	display.update();
	return {input: input, finish: finish, ok: ok};
};
