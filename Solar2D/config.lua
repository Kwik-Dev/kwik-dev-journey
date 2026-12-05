application = {
	content =
	{
		fps = 60,
		width = 320,
		height = 480,
		scale = "adaptive",
		-- scale = "letterbox",
		xAlign = "center",
		yAlign = "center",

		imageSuffix =
		{
			["@2x"] = 2.000,
			["@4x"] = 4.000
		},
	},

	-- `license` belongs to `application`, not to `application.content`: inside `content` Solar2D
	-- ignored it and printed "WARNING: unrecognized key: settings.content.license.google.key" on
	-- every boot. The key below is the template placeholder and only matters for Google Play
	-- licensing (LVL), which this app does not use — the store product is `iap_badger` + StoreKit.
	-- Delete the block rather than ship a placeholder if Android licensing is never wired up.
	license =
	{
		google =
		{
			key = "Please set your google license key",
		},
	},
 }