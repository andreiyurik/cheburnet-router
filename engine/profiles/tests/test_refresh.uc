import { test, eq, ok, summary } from "../../lib/assert.uc";
import { sh } from "../../lib/proc.uc";
import { normalize, mark_active } from "../profiles.uc";
import { merge } from "../subscription.uc";
import { writefile, readfile, access, mkdir, unlink, rmdir, lsdir, chmod } from "fs";

const REFRESH = sourcepath(0, true) + "/../refresh.uc";
const ID = "11111111-2222-3333-4444-555555555555";
const URL = "https://sub.example.com/new/TOKEN";
const link = (n) => `vless://${ID}@192.0.2.${n}:443?security=reality&pbk=KEY&sni=a.example.com`;
const DIRS = [ "", "/bin", "/etc", "/etc/profiles", "/engine", "/engine/install" ];

function sandbox() {
	let dir = trim(sh("mktemp -d /tmp/cheburnet-test.XXXXXX"));
	if (!match(dir, /^\/tmp\/cheburnet-test\.[A-Za-z0-9]{6}$/)) die("mktemp не дал временную папку");
	for (let sub in slice(DIRS, 1)) mkdir(dir + sub, 0o700);
	return dir;
}

function cleanup(dir) {
	for (let sub in reverse([ ...DIRS ])) {
		for (let name in lsdir(dir + sub) ?? []) unlink(`${dir}${sub}/${name}`);
		rmdir(dir + sub);
	}
}

function script(path, text) {
	writefile(path, "#!/bin/sh\n" + text);
	chmod(path, 0o700);
}

function refresh(dir, o) {
	writefile(dir + "/body", o.body ?? "");
	script(dir + "/bin/curl", `echo "$*" >> ${dir}/curl.log
direct=0
while [ $# -gt 0 ]; do
	[ "$1" = --interface ] && direct=1
	[ "$1" = -o ] && out="$2"
	shift
done
[ "$direct" = 1 ] || [ "${o.via ?? "tunnel"}" = tunnel ] || { printf 000; exit 7; }
cat ${dir}/body > "$out"
printf ${o.code ?? "200"}
exit ${o.code ? 22 : 0}
`);
	script(dir + "/bin/ubus", `echo '{"interface":[{"interface":"wan","up":true,"l3_device":"eth7","route":[{"target":"0.0.0.0","mask":0,"nexthop":"192.0.2.1"}]}]}'\n`);
	writefile(dir + "/engine/install/replace_vpn.uc",
		`import { stdin, writefile } from 'fs'; writefile('${dir}/replaced', join(' ', ARGV) + '|' + stdin.read('all'));`);
	writefile(dir + "/etc/install.json", sprintf("%J", { protocol: o.protocol ?? "vless" }));
	if (o.state) {
		writefile(dir + "/etc/profiles.json", sprintf("%J", o.state));
		for (let p in o.state.profiles) writefile(`${dir}/etc/profiles/${p.id}.conf`, link(substr(p.id, 1)));
	}
	return int(trim(sh(`printf '%s' '${o.url ?? URL}' | PATH=${dir}/bin:$PATH ENGINE_DIR=${dir}/engine ETC_CHEBURNET=${dir}/etc REASON_FILE=${dir}/reason ucode -R ${REFRESH} --set > ${dir}/out 2>&1; echo $?`)));
}

function saved() {
	return merge(normalize(null), [ { name: "S1", link: link(1) }, { name: "S2", link: link(2) } ], () => null, URL).state;
}

test("серверы и адрес подписки сохранены, секреты закрыты", () => {
	let dir = sandbox();
	eq(refresh(dir, { body: link(1) + "\n" + link(2) }), 0, readfile(dir + "/out"));
	eq(length(json(readfile(dir + "/etc/profiles.json")).profiles), 2);
	eq(trim(readfile(dir + "/etc/subscription")), URL);
	eq(trim(sh(`stat -c %a ${dir}/etc/subscription ${dir}/etc/profiles/p1.conf | sort -u`)), "600");
	let out = readfile(dir + "/out");
	ok(index(out, "TOKEN") < 0 && index(out, ID) < 0, "в журнале нет доступа");
	let file = match(readfile(dir + "/curl.log"), /-o ([^ ]+)/)[1];
	ok(!access(file), "временный файл убран");
	cleanup(dir);
});

test("туннель мёртв — вторая попытка напрямую через канал интернета", () => {
	let dir = sandbox();
	eq(refresh(dir, { body: link(1), via: "direct" }), 0, readfile(dir + "/out"));
	ok(index(readfile(dir + "/curl.log"), "--interface eth7") > 0);
	cleanup(dir);
});

test("отказ сервиса и мусор не трогают сохранённое", () => {
	for (let c in [ [ { body: "x", code: "404" }, "не признал эту подписку (ответ 404)" ], [ { body: "x", code: "502" }, "ошибкой 502" ],
	                [ { body: "<html>" }, "не список серверов" ], [ { url: "http://a.example/x" }, "начинается с https://" ] ]) {
		let dir = sandbox();
		eq(refresh(dir, { state: saved(), ...c[0] }), 1);
		ok(index(readfile(dir + "/reason"), "subscription:") == 0);
		ok(index(readfile(dir + "/reason"), c[1]) >= 0, readfile(dir + "/reason"));
		eq(length(json(readfile(dir + "/etc/profiles.json")).profiles), 2);
		ok(!access(dir + "/etc/subscription"));
		cleanup(dir);
	}
});

test("у подключённого сервера новые настройки идут через проверку с откатом", () => {
	let state = mark_active(saved(), "p1", 1, false), body = link(8) + "#S1\n" + link(2) + "#S2";
	let dir = sandbox();
	eq(refresh(dir, { state, body }), 0);
	eq(readfile(dir + "/replaced"), "--profile p1|" + link(8) + "#S1");
	eq(readfile(dir + "/etc/profiles/p1.conf"), link(1), "пока не проверено — прежний");
	cleanup(dir);
	dir = sandbox();
	eq(refresh(dir, { state, protocol: "awg", body }), 0);
	ok(!access(dir + "/replaced"), "другой протокол активен — туннель не трогаем");
	cleanup(dir);
});

exit(summary());
