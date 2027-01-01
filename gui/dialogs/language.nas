# Switches the language of the windows. Their texts are written when they open, so
# the open ones are closed and come back on the same page and in the same place.
var applyLanguage = func {
	var chinese = wantsChinese();
	if (chinese == isChinese) return;
	# Taking the swap page away would stop a car that is parking itself.
	if (!batteryWindow.canAttach()) return settimer(applyLanguage, 1, 1);

	var reopen = [];
	foreach (var window; [batteryWindow, teleportWindow]) {
		if (window._window == nil or window._host != nil) continue;
		append(reopen, [window, window._page]);
		window.close();
	}
	var page = vehicleDialog._page;
	var place = vehicleDialog.is_open() ? vehicleDialog._window.getPosition() : nil;
	vehicleDialog.close();

	# page.nas is loaded once for the windows and once for the swap and map pages.
	isChinese = followme.isChinese = chinese;

	foreach (var entry; reopen) entry[0].open(entry[1]);
	if (place == nil) return;
	vehicleDialog.open(page);
	vehicleDialog._window.setPosition(place[0], place[1]);
};
# Not within the click that made the choice: it still uses the window.
setlistener("/systems/language", func settimer(applyLanguage, 0, 1), 0, 0);
