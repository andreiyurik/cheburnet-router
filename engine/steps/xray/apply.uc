import { stdin } from "fs";
import { parse_link, build_config, build_iface_ops, build_arm_ops } from "./xray.uc";
import { component_ready, write_config, restart_service, apply_network, disarm, teardown, configured,
         processes_up, link_up } from "./runtime.uc";

let action = ARGV[0] ?? "";

function refuse(error) {
	warn("xray: " + error + "\n");
	exit(1);
}

if (action == "--teardown") {
	teardown();
	print("xray: туннель VLESS снят\n");
	exit(0);
}

if (action == "--disarm") {
	disarm();
	print("xray: маршрут снят, настройки сервера на месте\n");
	exit(0);
}

if (action == "--arm") {
	if (!configured()) refuse("нет настроек сервера VLESS");
	if (!(processes_up() && link_up()) && !restart_service()) warn("xray: туннель не поднялся — проверьте сервер\n");
	if (!apply_network(true)) refuse("маршрут туннеля не записан");
	print("xray: маршрут вооружён\n");
	exit(0);
}

let link = parse_link(stdin.read("all"));
if (!link.ok) refuse(link.error);

if (action == "--dry-run") {
	for (let op in build_arm_ops()) print("  " + op + "\n");
	exit(0);
}

if (!component_ready()) refuse("компонент Xray не установлен");
let failure = write_config(link);
if (failure) refuse(failure);
if (!restart_service()) refuse("Xray не запустился");
if (action != "--conf-only" && !apply_network(action != "--no-arm")) refuse("интерфейс туннеля не записан");
printf("xray: применено — сервер %s:%d%s\n", link.host, link.port, action == "--no-arm" ? " (маршрут ещё не вооружён)" : "");
