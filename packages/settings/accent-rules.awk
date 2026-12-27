# Tare: the rules of GTK 3's Adwaita that carry its blue, with a colour's name where the blue was. desktop-settings
# runs it, in the C locale.
# From one of the theme's style sheets, read as input: every rule that carries the theme's blue, with only the
# declarations that have it, and @tare_accent where the blue was. A darker or lighter blue becomes that colour
# mixed with black or white, as much as gives the theme's own shade when the colour is its blue. The colour names
# the theme gives an app's own style sheet (theme_selected_bg_color) follow. Fails when the sheet has no such rule.
function hexval(text, i, value) {
	value = 0
	text = tolower(text)
	for (i = 1; i <= length(text); i++) value = value * 16 + index("0123456789abcdef", substr(text, i, 1)) - 1
	return value
}
# Whether a colour is one of the blues of the theme: its hue, and enough of it to tell from a grey.
function is_accent(r, g, b, max, min, hue) {
	max = r > g ? r : g
	if (b > max) max = b
	min = r < g ? r : g
	if (b < min) min = b
	if (max == 0 || (max - min) / max < 0.35 || max != b) return 0
	hue = 4 + (r - g) / (max - min)
	return hue >= 3.3 && hue <= 4.02
}
function distance(r, g, b, r2, g2, b2, d, e) {
	d = r > r2 ? r - r2 : r2 - r
	e = g > g2 ? g - g2 : g2 - g
	if (e > d) d = e
	e = b > b2 ? b - b2 : b2 - b
	return e > d ? e : d
}
# The name that stands for a blue: the accent itself, or the accent mixed with as much black or white as
# brings the blue of the theme closest to this one.
function name_of(r, g, b, key, p, d, best, found) {
	key = r "," g "," b
	if (key in names) return names[key]
	best = distance(r, g, b, base_r, base_g, base_b)
	found = "tare_accent"
	for (p = 1; p <= 99; p++) {
		d = distance(r, g, b, base_r * (100 - p) / 100, base_g * (100 - p) / 100, base_b * (100 - p) / 100)
		if (d < best) {
			best = d
			found = sprintf("tare_accent_k%02d", p)
		}
		d = distance(r, g, b, base_r + (255 - base_r) * p / 100, base_g + (255 - base_g) * p / 100,
			base_b + (255 - base_b) * p / 100)
		if (d < best) {
			best = d
			found = sprintf("tare_accent_w%02d", p)
		}
	}
	if (found != "tare_accent" && !(found in defined)) {
		defined[found] = 1
		defines = defines sprintf("@define-color %s mix(@tare_accent, %s, 0.%s);\n", found,
			found ~ /_k..$/ ? "black" : "white", substr(found, length(found) - 1))
	}
	return names[key] = found
}
# A declaration with the names of the accent where its blues were, or nothing when it has no blue.
function recoloured(text, out, hit, token, part, n, r, g, b) {
	out = ""
	hit = 0
	while (match(text, /#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]|rgba?\([^()]*\)/)) {
		token = substr(text, RSTART, RLENGTH)
		out = out substr(text, 1, RSTART - 1)
		text = substr(text, RSTART + RLENGTH)
		if (token ~ /^#/) {
			r = hexval(substr(token, 2, 2))
			g = hexval(substr(token, 4, 2))
			b = hexval(substr(token, 6, 2))
			n = 3
		} else {
			n = split(token, part, /[(), ]+/) - 2
			r = part[2] + 0
			g = part[3] + 0
			b = part[4] + 0
		}
		if ((n != 3 && n != 4) || !is_accent(r, g, b)) {
			out = out token
			continue
		}
		hit = 1
		out = out (n == 4 ? "alpha(@" name_of(r, g, b) ", " part[5] ")" : "@" name_of(r, g, b))
	}
	return hit ? out text : ""
}
{ sheet = sheet $0 "\n" }
END {
	gsub(/\/\*[^*]*\*+([^\/*][^*]*\*+)*\//, "", sheet)
	# The blue of the theme, which every other blue is told from.
	if (!match(sheet, /@define-color theme_selected_bg_color #[0-9a-fA-F]+/)) exit 1
	base = substr(sheet, RSTART + RLENGTH - 6, 6)
	base_r = hexval(substr(base, 1, 2))
	base_g = hexval(substr(base, 3, 2))
	base_b = hexval(substr(base, 5, 2))
	blocks = split(sheet, block, "}")
	for (rule = 1; rule <= blocks; rule++) {
		at = index(block[rule], "{")
		if (!at) {
			# The names the theme gives its colours for the style sheet of an app, the ones that are blue.
			count = split(block[rule], declaration, ";")
			for (i = 1; i <= count; i++)
				if (match(declaration[i], /@define-color [a-z_]+ /)) {
					name = substr(declaration[i], RSTART, RLENGTH)
					text = recoloured(substr(declaration[i], RSTART + RLENGTH))
					if (text != "") named = named name text ";\n"
				}
			continue
		}
		selector = substr(block[rule], 1, at - 1)
		gsub(/[ \t\r\n]+/, " ", selector)
		sub(/^ /, "", selector)
		sub(/ $/, "", selector)
		# Not the steps of an animation, nor what holds them.
		if (selector == "" || selector ~ /^(@|from$|to$|[0-9.]+%$)/) continue
		count = split(substr(block[rule], at + 1), declaration, ";")
		body = ""
		for (i = 1; i <= count; i++) {
			gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", declaration[i])
			text = recoloured(declaration[i])
			if (text != "") body = body " " text ";"
		}
		if (body != "") out = out selector " {" body " }\n"
	}
	if (out == "") exit 1
	printf "%s%s%s", defines, out, named
}
