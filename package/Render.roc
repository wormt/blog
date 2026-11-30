# Copyright (C) 2026  wormt <209373679+wormt@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

app [main!] {
	pf: platform "https://github.com/lukewilliamboswell/basic-ssg/releases/download/0.16.2/5A3CxTLQNwJ4g1Fx1DCCx7du6bytCLUKJ6KnJ7f19JyG.tar.zst",
	xml: "https://github.com/niclas-ahden/roc-xml/releases/download/2.0.5/8mU1KkLF5L8UhHVrYwY66QCwH73omXWgDuwhn26ZjJab.tar.zst",
}

import pf.Path
import pf.OsStr
import pf.SSG
import pf.Html
import pf.HtmlAttributes
import Frontmatter exposing [Metadata, extract_body, parse_frontmatter!]
import xml.Document
import xml.Element
import xml.Node

## Render

render_page! : SSG.Page, Path.Path => Try({}, [ReadError(Str), ParseError(Str), WriteError(Str), ..others])
render_page! = |page, output_dir| {
	source = SSG.read_source!(page)?
	fm = parse_frontmatter!(source)
	body_str = extract_body(source)
	body_html =
		SSG.render_markdown!({ source_path: page.source_path, markdown: body_str })?
			|> Str.replace_each("\n</span></samp>", "</span></samp>")
			|> Str.replace_each("\n</samp>", "</samp>")
	meta_desc = if (fm.description.is_empty()) "" else fm.description

	filename_str = output_filename(page.output_path)
	output_path = Path.join(Path.unix("posts"), filename_str)

	page_node = post_document(fm.title, meta_desc, fm.date, fm.tags, body_html)

	SSG.write_file!({
		output_dir: output_dir,
		output_path: output_path,
		content: Html.render_document(page_node),
	})
}

output_filename : Path.Path -> Str
output_filename = |path|
	match path.filename() {
		Ok(fp) =>
			match fp.to_str() {
				Ok(s) => s
				Err(_) => "default.html"
			}
		Err(_) => "default.html"
	}

collect_metadata! : List(SSG.Page) => Try(List(PostInfo), [ReadError(Str), ParseError(Str), ..others])
collect_metadata! = |pages| {
	pages.fold_try!(
		[],
		|acc, page| {
			source = SSG.read_source!(page)?
			fm = parse_frontmatter!(source)
			post_url = "/posts/${output_filename(page.output_path)}"
			Ok(List.append(acc, { title: fm.title, date: fm.date, url: post_url, tags: fm.tags, description: fm.description }))
		},
	)
}

render_index_page! : List(PostInfo), Path.Path => Try({}, [WriteError(Str), ..others])
render_index_page! = |posts, output_dir| {
	output_path = Path.join(Path.unix("posts"), "index.html")
	SSG.write_file!({
		output_dir: output_dir,
		output_path: output_path,
		content: Html.render_document(html_index_page(posts)),
	})
}

render_home_page! : List(PostInfo), Path.Path => Try({}, [WriteError(Str), ..others])
render_home_page! = |posts, output_dir| {
	output_path = Path.unix("index.html")
	SSG.write_file!({
		output_dir: output_dir,
		output_path: output_path,
		content: Html.render_document(html_home_page(posts)),
	})
}

## Atom feed

site_url : Str
site_url = "https://brainworm.homes"

atom_date : Str -> Str
atom_date = |date|
	if date.contains("T") {
		date
	} else {
		date.concat("T00:00:00Z")
	}

feed_updated : List(PostInfo) -> Str
feed_updated = |posts|
	match posts {
		[first, ..] => atom_date(first.date)
		[] => "2026-01-01T00:00:00Z"
	}

feed_entry : PostInfo -> Node
feed_entry = |post| {
	href = site_url.concat(post.url)
	categories = List.map(post.tags, |tag| Node.element("category", Dict.single("term", tag), []))
	Node.element(
		"entry",
		Dict.empty(),
		[
			Node.element("title", Dict.empty(), [Node.text(post.title)]),
			Node.element("link", Dict.from_list([("rel", "alternate"), ("type", "text/html"), ("href", href)]), []),
			Node.element("id", Dict.empty(), [Node.text(href)]),
			Node.element("updated", Dict.empty(), [Node.text(atom_date(post.date))]),
			Node.element("summary", Dict.empty(), [Node.text(post.description)]),
		].concat(categories),
	)
}

render_feed! : List(PostInfo), Path.Path => Try({}, [WriteError(Str), InvalidXml(List(Element.Problem)), ..others])
render_feed! = |posts, output_dir| {
	root = Element.new(
		"feed",
		Dict.from_list([("xmlns", "http://www.w3.org/2005/Atom")]),
		[
			Node.element("title", Dict.empty(), [Node.text("brainworm.homes")]),
			Node.element("id", Dict.empty(), [Node.text(site_url.concat("/"))]),
			Node.element("updated", Dict.empty(), [Node.text(feed_updated(posts))]),
			Node.element("author", Dict.empty(), [Node.element("name", Dict.empty(), [Node.text("wormt")])]),
		].concat(List.map(posts, feed_entry)),
	)?
	SSG.write_file!({
		output_dir: output_dir,
		output_path: Path.unix("feed.xml"),
		content: Document.render(root),
	})
}

render_all! : List(SSG.Page), Path.Path => Try({}, [ReadError(Str), ParseError(Str), WriteError(Str), InvalidXml(List(Element.Problem)), ..others])
render_all! = |pages, output_dir| {
	metadata = collect_metadata!(pages)?
	render_home_page!(List.take_first(metadata, 5), output_dir)?
	render_index_page!(metadata, output_dir)?
	render_feed!(metadata, output_dir)?
	render_individual_pages!(pages, output_dir)
}

render_individual_pages! : List(SSG.Page), Path.Path => Try({}, [ReadError(Str), ParseError(Str), WriteError(Str), ..others])
render_individual_pages! = |pages, output_dir|
	match pages {
		[] => Ok({})
		[page, .. as rest] => {
			render_page!(page, output_dir)?
			render_individual_pages!(rest, output_dir)
		}
	}

main! : List(OsStr) => Try({}, [Exit(I32), PagesError(Str), ReadError(Str), ParseError(Str), WriteError(Str), InvalidXml(List(Element.Problem)), ..others])
main! = |args|
	match args.drop_first(1) {
		[input_dir_arg, output_dir_arg] => {
			input_dir = Path.from_os_str(input_dir_arg)
			output_dir = Path.from_os_str(output_dir_arg)

			pages = SSG.markdown_pages!(input_dir)?
			render_all!(pages, output_dir)?
			Ok({})
		}
		_ => Err(Exit(1))
	}

## Templates

PostInfo : {
	title : Str,
	date : Str,
	url : Str,
	tags : List(Str),
	description : Str,
}

html_document : Str, Str, List(Str), List(Html.Node) -> Html.Node
html_document = |title, meta_desc, css_hrefs, body_children| {
	description_nodes = if (meta_desc.is_empty()) [] else [Html.meta([HtmlAttributes.name("description"), HtmlAttributes.content(meta_desc)])]
	css_nodes = List.map(css_hrefs, |href| Html.link([HtmlAttributes.rel("stylesheet"), HtmlAttributes.href(href)]))
	head_children =
		[
			Html.meta([HtmlAttributes.charset("utf-8")]),
			Html.meta([HtmlAttributes.name("viewport"), HtmlAttributes.content("width=device-width,initial-scale=1")]),
			Html.title([], [Html.text(title)]),
		]
			.concat(description_nodes)
			.concat(css_nodes)
	Html.html(
		[HtmlAttributes.lang("en")],
		[
			Html.head([], head_children),
			Html.body([], body_children),
		],
	)
}

join_nodes : List(Html.Node), Html.Node -> List(Html.Node)
join_nodes = |nodes, separator|
	match nodes {
		[] => []
		[first, .. as rest] => rest.fold([first], |acc, node| acc.append(separator).append(node))
	}

posts_nav : Html.Node
posts_nav = Html.nav([], [Html.a([HtmlAttributes.href("/")], [Html.text("$HOME")])])

home_nav : Html.Node
home_nav = Html.nav(
	[],
	[
		Html.a([HtmlAttributes.href("/")], [Html.text("$HOME")]),
		Html.text(" "),
		Html.a([HtmlAttributes.href("/posts/")], [Html.text("posts")]),
	],
)

post_document : Str, Str, Str, List(Str), Str -> Html.Node
post_document = |title, meta_desc, date, tags, body|
	html_document(
		title,
		meta_desc,
		["/css/site.css"],
		[
			posts_nav,
			Html.article(
				[],
				[
					Html.h1([], [Html.text(title)]),
					Html.div([HtmlAttributes.class("meta")], [Html.text(date)]),
					Html.fragment(join_nodes(List.map(tags, |t| Html.span([HtmlAttributes.class("tag")], [Html.text(t)])), Html.text(" "))),
					Html.div([HtmlAttributes.class("body")], [Html.raw(body)]),
				],
			),
			footer_node,
		],
	)

html_index_entry : Str, PostInfo -> Html.Node
html_index_entry = |cls, post| {
	class_attrs = if (cls.is_empty()) [] else [HtmlAttributes.class(cls)]
	Html.fragment([
		Html.h2(class_attrs, [Html.a([HtmlAttributes.href(post.url)], [Html.text(post.title)])]),
		Html.p([HtmlAttributes.class("meta")], [Html.text(post.description)]),
		Html.p([HtmlAttributes.class("meta")], [Html.text(post.date)]),
	])
}

html_index_page : List(PostInfo) -> Html.Node
html_index_page = |posts|
	html_document(
		"Posts",
		"",
		["/css/site.css"],
		[
			posts_nav,
			Html.h1([], [Html.text("Posts")]),
			Html.fragment(List.map(posts, |p| html_index_entry("", p))),
			footer_node,
		],
	)

html_home_page : List(PostInfo) -> Html.Node
html_home_page = |posts|
	html_document(
		"brainworm.homes",
		"",
		["/css/base.css", "/css/home.css"],
		[
			home_nav,
			Html.main(
				[HtmlAttributes.class("home")],
				[
					Html.h1([], [Html.text("brainworm.homes")]),
					Html.p([HtmlAttributes.class("meta")], [Html.text("hi, i'm wormt.")]),
					Html.div([HtmlAttributes.class("columns")], [home_about_section, home_contact_section]),
					Html.div(
						[HtmlAttributes.class("columns-rev")],
						[
							Html.section(
								[HtmlAttributes.id("posts")],
								[
									Html.h2([], [Html.text("recent posts")]),
									Html.fragment(List.map(posts, |p| html_index_entry("post-entry", p))),
									Html.p([], [Html.a([HtmlAttributes.href("/posts/")], [Html.text("all posts →")])]),
								],
							),
							home_fetch_section,
						],
					),
					home_badges_section,
					# home_webring_section,
				],
			),
			Html.div(
				[HtmlAttributes.class("dvd-overlay"), HtmlAttributes.id("screensaver")],
				[Html.div([HtmlAttributes.class("dvd-screen"), HtmlAttributes.id("dvd-screen")], [])],
			),
			Html.script([HtmlAttributes.src("/js/screensaver.js"), HtmlAttributes.defer("")], []),
			footer_node,
		],
	)

home_about_section : Html.Node
home_about_section = Html.section(
	[HtmlAttributes.id("about")],
	[
		Html.h2([], [Html.text("about")]),
		Html.p([], [Html.text("hi, im wormt.")]),
		Html.p([], [Html.text("I touch computers sometimes.")]),
		Html.p([], [Html.text("This website is built by a blog generator I wrote. Roc lang is used for HTML, Dart Sass for CSS, Nix+Fedora bootc for the OS, and Java+Pulumi for deploying the bootc image to Azure. There is also a script written in Racket for SSL certificate management.")]),
	],
)

home_contact_section : Html.Node
home_contact_section = Html.section(
	[HtmlAttributes.id("contact")],
	[
		Html.h2([], [Html.text("contact")]),
		Html.ul(
			[],
			[
				Html.li(
					[],
					[
						Html.text("email: wormt <AT> brainworm [d0t] homes "),
						Html.a([HtmlAttributes.href("https://keys.openpgp.org/search?q=wormt%40brainworm.homes")], [Html.text("[PGP]")]),
					],
				),
				Html.li(
					[],
					[
						Html.text("signal: "),
						Html.a([HtmlAttributes.href("sgnl://signal.me/#eu/wHd5AQFhcfg2lIZytRybPCT4TdfMhvwG7Ctbaz0_ZDn2N_XURKJLIr20fH02v3IM")], [Html.text("hyphen.99")]),
					],
				),
				Html.li([], [Html.text("irc: l0b0t0my")]),
				Html.li([], [Html.text("matrix: @rippsi:unredacted.org")]),
				Html.li([], [Html.text("xmpp: ask")]),
				Html.li([], [Html.text("discord: ask")]),
			],
		),
		Html.p(
			[HtmlAttributes.class("wrap")],
			[
				Html.a([HtmlAttributes.href("https://age-encryption.org")], [Html.text("age")]),
				Html.text(": age1vruuj5f3c4mt8w3fcur2wfztf566vj0pdeta3j4tfu2p84ualpaqacdcdl"),
			],
		),
		Html.p([HtmlAttributes.class("wrap")], [Html.text("xmr: 42arGdsJssv9fVkjmnESwsFqw6jEVFVpHhXgMUESo7LP4fFTHXYzbkXNLjNsB4cefFKaHX3fWopcuSSxpsvrxoqFKxjhxr3")]),
	],
)

fetch_art : Str
fetch_art =
	[
		"              ==++++++++++                 OS: secureblue (powered by Fedora Atomic) x86_64",
		"         :========++++++++++++:            Host: B650I Lightning WiFi",
		"       ===============+++++++++++          Kernel: Linux 7.1.5-201.secureblue.1.fc44.x86_64",
		"     ====================++++++++++        Shell: nushell 0.115.1",
		"   :=============#%@@@%=====++++++++-      Terminal: ghostty 1.3.1-2.fc44",
		"  -============%@%====%@@========+++++     DE: GNOME 50.3",
		" -============%@#======@@==========+++-    WM: Mutter (Wayland)",
		".=============%@+======@@==============.   CPU: AMD Ryzen 5 9600X (6) @ 5.49 GHz - 76.2°C",
		"--=========+@@@@@@@@@@@@@@@%+==========-   CPU Cache (L1): 6x48.00 KiB (D), 6x32.00 KiB (I)",
		"------=====%@@@@@@@@@@@@@@@@*===========   CPU Cache (L2): 6x1.00 MiB (U)",
		"---------==%@@@@@@@%%@@@@@@@*===========   CPU Cache (L3): 32.00 MiB (U)",
		":----------%@@@@@#===+%@@@@@*==========-   GPU 1: Intel Arc B580 (0) @ 2.85 GHz - (12 GiB)",
		" ----------%@@@@@%===*@@@@@@*==========.   GPU 2: AMD Radeon Graphics (2) @ 2.20 GHz - (512 MiB)",
		" :---------%@@@@@@@@@@@@@@@@*=========-    Memory: 23.11 GiB / 30.43 GiB (76%)",
		"  :--------%@@@@@@@@@@@@@@@@*========-     Swap (/dev/zram0): 8.00 GiB / 8.00 GiB (100%)",
		"   :--------+##############+========:      Disk (/): 26.27 MiB / 26.27 MiB (100%) - overlay",
		"     -------------------------====-        Disk (/etc): 84.35 GiB / 99.94 GiB (84%) - xfs",
		"       --------------------------          Disk (/var/home): 759.60 GiB / 799.61 GiB (95%) - xfs",
		"         .--------------------.            Disk (/var/log): 592.80 MiB / 3.94 GiB (15%) - xfs",
		"              ------------                 Packages: 387 (brew), 76 (flatpak-user), 2160 (rpm)",
	]
		|> Str.join_with("\n")
		|> Str.concat("\n")

home_fetch_section : Html.Node
home_fetch_section = Html.section(
	[HtmlAttributes.id("fetch")],
	[
		Html.h2([], [Html.text("fetch")]),
		Html.pre([], [Html.samp([], [Html.span([HtmlAttributes.class("fetch-art")], [Html.text(fetch_art)])])]),
	],
)

home_badges_section : Html.Node
home_badges_section = Html.section(
	[HtmlAttributes.id("badges")],
	[
		Html.h2([], [Html.text("badges")]),
		Html.div([HtmlAttributes.class("badge-grid")], List.map(badges, html_badge)),
	],
)

home_webring_section : Html.Node
home_webring_section = Html.section(
	[HtmlAttributes.id("webring")],
	[
		Html.h2([], [Html.text("webring")]),
		Html.p(
			[HtmlAttributes.class("webring-nav")],
			join_nodes(
				[
					Html.a([HtmlAttributes.href("#")], [Html.text("← prev")]),
					Html.a([HtmlAttributes.href("#")], [Html.text("some webring")]),
					Html.a([HtmlAttributes.href("#")], [Html.text("random")]),
					Html.a([HtmlAttributes.href("#")], [Html.text("next →")]),
				],
				Html.text(" "),
			),
		),
	],
)

footer_node : Html.Node
footer_node = Html.footer(
	[],
	[
		Html.a(
			[HtmlAttributes.href("https://github.com/wormt/blog")],
			[Html.text("[source]")],
		),
		Html.text(" | "),
		Html.a(
			[HtmlAttributes.href("https://github.com/cracktherapy3/website")],
			[Html.text("[screensaver: cracktherapy3]")],
		),
		Html.text(" | Content CC BY-SA 4.0 | Site code AGPL-3.0-or-later"),
	],
)

## Badges

html_badge : { src : Str, alt : Str, href : Str } -> Html.Node
html_badge = |badge|
	Html.a(
		[HtmlAttributes.href(badge.href)],
		[
			Html.img([
				HtmlAttributes.src(badge.src),
				HtmlAttributes.alt(badge.alt),
				HtmlAttributes.loading("lazy"),
			]),
		],
	)

badges : List({ src : Str, alt : Str, href : Str })
badges = [
	{ src: "/badges/brainworm.webp", alt: "brainworm.homes", href: "https://brainworm.homes/" },
	{ src: "/badges/freerobuxextremist.webp", alt: "freerobuxextremist.com", href: "https://freerobuxextremist.com/" },
	{ src: "/badges/wormpinkbadge.webp", alt: "wormpinkbadge", href: "https://worm.pink/" },
	{ src: "/badges/nocarrier.gif", alt: "cute tomboys on this website: nocarrier.fail", href: "https://nocarrier.fail/" },
	{ src: "/badges/stamp_pleroma_now.png", alt: "pleroma now", href: "https://pleroma.social/" },
	{ src: "/badges/servfail-88_31.png", alt: "servfail authoritative dns", href: "https://servfail.network/" },
	{ src: "/badges/ccmd-love.gif", alt: "coralcmd pubnix", href: "https://coralcmd.net/" },
	{ src: "/badges/lain_angelic-trust.jpg", alt: "serial experiments lain", href: "http://lain.angelic-trust.net/" },
	{ src: "/badges/fedora.gif", alt: "fedora", href: "https://fedoraproject.org/" },
	{ src: "/badges/poweredbynixos.png", alt: "poweredbynixos", href: "https://github.com/nix-caliga/nix-caliga" },
	{ src: "/badges/sun.gif", alt: "sun microsystems", href: "https://illumos.org/" },
	{ src: "/badges/grapheneos.gif", alt: "grapheneos", href: "https://grapheneos.org/" },
	{ src: "/badges/ed.webp", alt: "ed", href: "https://www.gnu.org/software/ed/" },
	{ src: "/badges/vim_a.gif", alt: "vim", href: "https://www.vim.org/" },
	{ src: "/badges/nocookie.gif", alt: "nocookie", href: "https://brainworm.homes/" },
	{ src: "/badges/nojs.gif", alt: "nojs", href: "https://brainworm.homes/" },
	{ src: "/badges/deadlyprogramming.gif", alt: "deadlyprogramming", href: "https://brainworm.homes/" },
	{ src: "/badges/seedyourtorrents.gif", alt: "seedyourtorrents", href: "https://brainworm.homes/" },
	{ src: "/badges/eff.png", alt: "eff", href: "https://www.eff.org/" },
	{ src: "/badges/tor.gif", alt: "tor", href: "https://pomf2.lain.la/f/bp5zmzq7.mp4" },
	{ src: "/badges/fuckdrm.gif", alt: "fuckdrm", href: "https://www.defectivebydesign.org/" },
	{ src: "/badges/ipv6.gif", alt: "ipv6", href: "https://brainworm.homes/" },
	{ src: "/badges/lynx_enh.gif", alt: "lynx enh", href: "https://lynx.invisible-island.net/" },
	{ src: "/badges/monero-now.gif", alt: "monero now", href: "https://www.getmonero.org/" },
	{ src: "/badges/mousepow.gif", alt: "mousepow", href: "https://web.archive.org/web/20241203100136/https://ratmaxx.ing/" },
	{ src: "/badges/osamasux.gif", alt: "osamasux", href: "https://navy.com/" },
	{ src: "/badges/raspberryheaven.png", alt: "raspberryheaven", href: "https://en.wikipedia.org/wiki/Azumanga_Daioh" },
	{ src: "/badges/sucks.gif", alt: "sucks", href: "https://brainworm.homes/" },
	{ src: "/badges/ffmpeg.gif", alt: "ffmpeg", href: "https://ffmpeg.org/" },
	{ src: "/badges/ie_exploder.gif", alt: "ie exploder", href: "https://en.wikipedia.org/wiki/IEs4Linux" },
	{ src: "/badges/bunbrowser.gif", alt: "bunbrowser", href: "https://github.com/netsurf-plan9/nsport" },
	{ src: "/badges/joebidenapproved.webp", alt: "joebidenapproved", href: "https://fuckgov.org/@joebiden" },
	{ src: "/badges/assadapproved.webp", alt: "assadapproved", href: "https://files.catbox.moe/87xzfk.mp4" },
	{ src: "/badges/miku.gif", alt: "miku", href: "https://files.catbox.moe/ckg2mr.mp4" },
	{ src: "/badges/konko.gif", alt: "konko", href: "https://files.catbox.moe/iweerz.mp4" },
	{ src: "/badges/hello_kitty.gif", alt: "hello kitty", href: "https://files.catbox.moe/rj3y7h.gif" },
	{ src: "/badges/capybara.png", alt: "capybara", href: "https://github.com/looskie/capybara-api" },
	{ src: "/badges/containsasbestos.webp", alt: "containsasbestos", href: "https://brainworm.homes/" },
	{ src: "/badges/banporn.gif", alt: "banporn", href: "https://brainworm.homes/" },
	{ src: "/badges/cc-by-sa.gif", alt: "cc by sa", href: "https://creativecommons.org/licenses/by-sa/4.0/" },
	{ src: "/badges/agpl3pin.gif", alt: "agpl3pin", href: "https://www.gnu.org/licenses/agpl-3.0.html" },
]
