<script>
  import { onDestroy, tick } from 'svelte';
  import { cheburnet, login, isLoggedIn, logout, isAccessDenied } from '../ubus.js';
  import { FORCED_LABELS, heroKind, switchTargets, tunnelRowText, protocolInfo, checkConf, SUPPORT } from '../logic.js';
  import { viewFromHash, heroView, repairPlan, repairRefusal, repairFailure, REPAIR_DONE, uplinkView } from '../panel.js';
  import { addressWord } from '../domains.js';
  import * as Alert from '$lib/components/ui/alert/index.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import Textarea from '$lib/components/ui/textarea/textarea.svelte';
  import RadioCard from '$lib/components/ui/radio-card/radio-card.svelte';
  import Modal from '$lib/components/ui/modal/modal.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';
  import DetailsGroup from '$lib/components/DetailsGroup.svelte';
  import LogView from '$lib/components/LogView.svelte';
  import StatusIcon from '$lib/components/StatusIcon.svelte';
  import StatusList from '$lib/components/StatusList.svelte';
  import StatusRow from '$lib/components/StatusRow.svelte';
  import ConfCheck from '$lib/components/ConfCheck.svelte';
  import FileButton from '$lib/components/FileButton.svelte';
  import Hero from '$lib/components/panel/Hero.svelte';
  import Tile from '$lib/components/panel/Tile.svelte';
  import Flag from '$lib/components/panel/Flag.svelte';
  import Sticker from '$lib/components/panel/Sticker.svelte';
  import Sites from '$lib/components/panel/Sites.svelte';
  import LoginGate from '$lib/components/panel/LoginGate.svelte';
  import * as Card from '$lib/components/ui/card/index.js';
  import * as Item from '$lib/components/ui/item/index.js';
  import { Kbd } from '$lib/components/ui/kbd/index.js';
  import { Skeleton } from '$lib/components/ui/skeleton/index.js';
  import ShieldCheck from '@lucide/svelte/icons/shield-check';
  import House from '@lucide/svelte/icons/house';
  import Plane from '@lucide/svelte/icons/plane';
  import Wrench from '@lucide/svelte/icons/wrench';
  import Search from '@lucide/svelte/icons/search';
  import Settings2 from '@lucide/svelte/icons/settings-2';
  import ChevronLeft from '@lucide/svelte/icons/chevron-left';
  import KeyRound from '@lucide/svelte/icons/key-round';
  import LifeBuoy from '@lucide/svelte/icons/life-buoy';
  import Stethoscope from '@lucide/svelte/icons/stethoscope';
  import RotateCcw from '@lucide/svelte/icons/rotate-ccw';
  import TriangleAlert from '@lucide/svelte/icons/triangle-exclamation-point';
  import LogOut from '@lucide/svelte/icons/log-out';
  import Wifi from '@lucide/svelte/icons/wifi';
  import Heart from '@lucide/svelte/icons/heart';

  let { onReinstall } = $props();

  let view = $state(viewFromHash(location.hash));
  let serverOpened = $state(false);
  $effect(() => { if (view === 'server') serverOpened = true; });
  function onHash() {
    view = viewFromHash(location.hash);
    scrollTo(0, 0);
  }

  let s = $state(null);
  let error = $state('');
  let tunnelOpen = $state(false);
  let dangerOpen = $state(false);
  let action = $state('');
  let actionScope = $state('');
  let busy = $state(false);
  let pollFails = $state(0);
  function pollLost(scope) {
    pollFails++;
    if (pollFails !== 4) return;
    busy = false;
    actionScope = scope;
    action = 'Страница потеряла связь с роутером — операция продолжается на нём самом. '
      + 'Обновите страницу через минуту; если менялся адрес роутера — откройте новый.';
  }
  let replaceConf = $state('');
  let replacePhase = $state('idle');
  let replaceLog = $state('');
  let resetWord = $state('');
  let resetArmed = $state(false);
  let switchConfs = $state({ awg: '' });
  let switchTarget = $state('');
  let switchPhase = $state('idle');
  let switchLog = $state('');
  let timer = null;
  let replaceTimer = null;
  let switchTimer = null;
  let loggedIn = $state(isLoggedIn());
  let loginOpen = $state(false);
  let loginPass = $state('');
  let loginError = $state('');
  let loginAttempts = $state(0);
  let loginInput = $state(null);
  $effect(() => { if (loginOpen) loginInput?.focus(); });

  let retry = null;
  function askLogin(again = null) {
    if (loggedIn) { logout(); loggedIn = false; }
    retry = again;
    loginOpen = true;
  }
  $effect(() => {
    if (loginOpen) return;
    retry = null;
    providerSel = s?.dns_provider ?? '';
  });

  let serverName = $state('');
  async function loadServerName() {
    try {
      const { profiles = [] } = await cheburnet('list_profiles');
      serverName = (loggedIn && profiles.find((p) => p.active)?.name) || '';
    } catch (e) {
      if (isAccessDenied(e)) serverName = '';
    }
  }

  async function refresh() {
    try {
      s = await cheburnet('status');
      if (!busy && !loginOpen) providerSel = s.dns_provider ?? '';
      if (action === REPAIR_DONE && heroKind(s) !== 'up') action = '';
      error = '';
    } catch (e) {
      error = e.message;
    }
  }
  async function admin(label, fn, scope) {
    busy = true;
    action = '';
    actionScope = scope;
    try {
      await fn();
      if (action === '') action = `${label} — готово.`;
      await refresh();
    } catch (e) {
      if (isAccessDenied(e)) {
        askLogin(() => admin(label, fn, scope));
      } else {
        action = `${label}: ${e.message}`;
      }
    } finally {
      busy = false;
    }
  }

  function needLogin(e, what, scope, again) {
    busy = false;
    actionScope = scope;
    if (isAccessDenied(e)) askLogin(again);
    else action = `${what}: ${e.message}`;
  }

  async function doLogin() {
    loginError = '';
    try {
      await login(loginPass);
      loggedIn = true;
      const again = retry;
      loginOpen = false;
      loginPass = '';
      loginAttempts = 0;
      loadServerName();
      again?.();
    } catch (e) {
      loginAttempts += 1;
      loginPass = '';
      loginError = `Пароль не подошёл (попытка ${loginAttempts}). Нужен пароль роутера, заданный при установке.`;
    }
  }

  function doLogout() {
    logout();
    loggedIn = false;
    serverName = '';
  }

  const setMode = (mode) =>
    admin('Режим', async () => {
      const { paused } = await cheburnet('set_mode', { mode });
      if (paused) action = 'Режим сменили, но защита выключена: трафик идёт мимо VPN, пока вы её не включите.';
      else action = mode === 'travel' ? 'Режим «В поездке»: весь трафик идёт через VPN.' : 'Режим «Дома»: список сайтов снова работает.';
    }, 'home');

  const restart = (service, label) =>
    admin(`Перезапуск: ${label}`, () => cheburnet('service_restart', { service }), 'restart');

  const pause = (ms) => new Promise((done) => setTimeout(done, ms));
  let repairing = $state(false);
  let repairStep = $state('');
  let repairFailed = $state(false);
  let gone = false;
  async function repair(scope) {
    busy = true;
    repairFailed = false;
    action = '';
    actionScope = scope;
    try {
      await refresh();
      if (error) throw new Error(error);
      action = repairRefusal(heroKind(s));
      if (action) return;
      const plan = repairPlan(s);
      if (plan.length === 0) {
        action = 'Всё в порядке: туннель и DNS работают.';
        return;
      }
      repairing = true;
      for (const { service, label } of plan) {
        repairStep = `${label}…`;
        await cheburnet('service_restart', { service });
      }
      repairStep = 'Жду ответа сервера…';
      for (let i = 0; i < 15 && !gone; i++) {
        await pause(i === 0 ? 1000 : 3000);
        await refresh();
        if (!error && heroKind(s) === 'up') {
          action = REPAIR_DONE;
          return;
        }
      }
      repairFailed = true;
      action = repairFailure(heroKind(s));
    } catch (e) {
      if (isAccessDenied(e)) askLogin(() => repair(scope));
      else action = `Не получилось: ${e.message}`;
    } finally {
      busy = false;
      repairing = false;
    }
  }

  const pauseProtection = () => {
    if (!confirm('Выключить защиту и пустить интернет напрямую?\n\n'
      + 'Сайты откроются сразу, но трафик пойдёт мимо VPN, а kill-switch будет снят.\n'
      + 'Настройки сохранятся — вернуть защиту можно одной кнопкой.')) return;
    return admin('Аварийный режим', () => cheburnet('pause_protection'), 'home');
  };
  const resumeProtection = () =>
    admin('Возврат защиты', () => cheburnet('resume_protection'), 'home');
  let providerSel = $state('');
  const offline = $derived(s?.uplink?.active === null);
  const kind = $derived(repairing ? 'fixing' : heroKind(s) === 'down' && offline ? 'offline' : heroKind(s));
  const active = $derived(protocolInfo(s?.protocol));
  const travel = $derived(s?.mode === 'travel');
  const hero = $derived({
    ...heroView(kind, { mode: s?.mode, name: serverName, legacy: active.legacy, auto: s?.paused_auto }),
    ...(repairing && { text: repairStep }),
  });
  const provider = $derived(s?.dns_provider_desc);
  const target = $derived(switchTargets(s)[0]);
  const setProvider = (id) =>
    admin('Фильтр', async () => {
      try {
        await cheburnet('set_dns_provider', { provider: id });
      } catch (e) {
        if (!isAccessDenied(e)) providerSel = s.dns_provider;
        throw e;
      }
      action = 'Фильтр переключён. Устройства подхватят его в течение минуты.';
    }, 'dns');
  async function pickProvider(radio, id) {
    await setProvider(id);
    await tick();
    if (document.activeElement === document.body) radio.focus();
  }
  async function onReplaceFile(e) {
    const f = e.target.files?.[0];
    if (!f) return;
    replaceConf = await f.text();
  }
  async function onSwitchFile(e, id) {
    const f = e.target.files?.[0];
    if (!f) return;
    switchConfs[id] = await f.text();
  }
  let diagText = $state('');
  let diagRemoved = $state([]);
  let diagPhase = $state('idle');
  async function collectDiagnostics() {
    diagPhase = 'running';
    actionScope = 'support';
    action = '';
    try {
      const r = await cheburnet('diagnostics');
      diagText = r.text ?? '';
      diagRemoved = r.removed ?? [];
      diagPhase = 'ok';
    } catch (e) {
      diagPhase = 'fail';
      needLogin(e, 'Сбор отчёта', 'support', collectDiagnostics);
    }
  }
  function downloadDiagnostics() {
    const blob = new Blob([diagText], { type: 'text/plain' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'cheburnet-диагностика.txt';
    a.click();
    URL.revokeObjectURL(a.href);
  }
  async function replaceTunnel() {
    const conf = replaceConf.trim();
    actionScope = 'replace';
    const bad = checkConf(active.id, conf);
    if (bad) {
      action = bad;
      return;
    }
    busy = true;
    action = '';
    replaceLog = '';
    try {
      await cheburnet('replace_conf', { conf });
      replacePhase = 'running';
      replaceTimer = setInterval(pollReplace, 2000);
    } catch (e) {
      needLogin(e, 'Замена конфига', 'replace', replaceTunnel);
    }
  }

  async function pollReplace() {
    try {
      const p = await cheburnet('install_progress');
      pollFails = 0;
      replaceLog = p.log ?? '';
      if (p.done) {
        clearInterval(replaceTimer);
        replaceTimer = null;
        busy = false;
        actionScope = 'replace';
        if (p.result === 'ok') {
          replacePhase = 'ok';
          replaceConf = '';
          action = `Новый сервер применён (${active.name}) — трафик идёт через туннель.`;
        } else {
          replacePhase = 'fail';
          action = 'Новый сервер тоже не отозвался — прежний возвращён автоматически. Проверьте, что '
            + 'конфиг свежий и сервер жив.'
            + (active.file ? ' Не работают несколько подряд — сеть может не пропускать AmneziaWG: добавьте сервер VLESS.' : '');
        }
        await refresh();
      }
    } catch {
      pollLost('replace');
    }
  }

  async function obtainToken(again, scope = 'danger') {
    try {
      const t = await cheburnet('install_token');
      return t.token ?? '';
    } catch (e) {
      needLogin(e, 'Повторная настройка', scope, again);
      return null;
    }
  }

  async function reinstall(scope) {
    const t = await obtainToken(() => reinstall(scope), scope);
    if (t !== null) onReinstall(t);
  }
  let resetPhase = $state('idle');
  let resetToken = $state('');
  let resetTimer = null;
  const resetOk = $derived(resetWord.trim().toUpperCase() === 'RESET');
  const factoryReset = () =>
    admin('Сброс cheburnet', async () => {
      await cheburnet('factory_reset', { confirm: resetWord.trim().toUpperCase() });
      action = 'Снимаю конфигурацию — роутер вернётся к обычной маршрутизации.';
      resetWord = '';
      resetArmed = false;
      resetPhase = 'running';
      resetTimer = setInterval(pollReset, 2000);
    }, 'danger');

  async function pollReset() {
    try {
      const p = await cheburnet('install_progress');
      pollFails = 0;
      if (!p.done) return;
      clearInterval(resetTimer); resetTimer = null;
      actionScope = 'danger';
      if (p.result === 'ok') {
        resetPhase = 'ok';
        action = 'Готово: конфигурация cheburnet снята, роутер вернулся к обычной маршрутизации.';
        resetToken = (await obtainToken(async () => { resetToken = (await obtainToken()) ?? ''; })) ?? '';
      } else {
        resetPhase = 'fail';
        action = 'Сброс завершился с ошибкой — часть настройки могла остаться. '
          + 'Соберите диагностику (раздел «Помощь») и пришлите её.';
      }
      await refresh();
    } catch { pollLost('danger'); }
  }

  refresh();
  if (loggedIn) loadServerName();
  timer = setInterval(() => { refresh(); if (loggedIn) loadServerName(); }, 15000);
  onDestroy(() => {
    gone = true;
    if (timer) clearInterval(timer);
    if (replaceTimer) clearInterval(replaceTimer);
    if (switchTimer) clearInterval(switchTimer);
    if (resetTimer) clearInterval(resetTimer);
  });
  async function switchTo(p) {
    const conf = (switchConfs[p.id] ?? '').trim();
    actionScope = 'switch';
    const bad = checkConf(p.id, conf);
    if (bad) {
      action = bad;
      return;
    }
    switchTarget = p.id;
    busy = true; action = ''; switchLog = '';
    try {
      await cheburnet(p.switchMethod, { [p.confKey]: conf });
      switchPhase = 'running';
      switchTimer = setInterval(pollSwitch, 2000);
    } catch (e) {
      needLogin(e, 'Переключение', 'switch', () => switchTo(p));
    }
  }

  async function pollSwitch() {
    try {
      const p = await cheburnet('install_progress');
      pollFails = 0;
      switchLog = p.log ?? '';
      if (p.done) {
        clearInterval(switchTimer); switchTimer = null; busy = false;
        actionScope = 'switch';
        const to = protocolInfo(switchTarget).name;
        const from = active.name;
        if (p.result === 'ok') {
          switchPhase = 'ok';
          switchConfs[switchTarget] = '';
          action = `Переключено на ${to} — туннель работает.`;
        } else {
          switchPhase = 'fail';
          action = `Не удалось поднять ${to} — прежний туннель (${from}) возвращён автоматически. `
            + 'Проверьте, что конфиг вставлен целиком и сервер жив.';
        }
        await refresh();
      }
    } catch { pollLost('switch'); }
  }

</script>

<svelte:window onhashchange={onHash} />

{#snippet actionNote(scope)}
  {#if action && actionScope === scope}<p data-slot="action-note" role="status" class="rounded-2xl bg-primary px-4 py-3 text-primary-foreground">{action}</p>{/if}
{/snippet}

{#snippet pageTitle(text, back = false)}
  <div class="flex min-h-11 items-center gap-2">
    {#if back}<Button variant="card" size="icon" href="#home" aria-label="Назад"><ChevronLeft /></Button>{/if}
    <h2 class="font-display text-2xl">{text}</h2>
  </div>
{/snippet}

<div data-slot="panel" class="flex flex-col gap-3.5 pb-24">
  {#if error}
    <Alert.Root variant="destructive">
      <StatusIcon tone="bad" />
      <Alert.Body><Alert.Description><strong>Нет связи с роутером.</strong> Проверьте, что вы в его сети. Страница обновится сама.</Alert.Description></Alert.Body>
    </Alert.Root>
  {/if}

  {#if s && (serverOpened || view === 'server')}
  <div hidden={view !== 'server'} class="flex flex-col gap-3.5">
    {@render pageTitle('Сервер', true)}
    {#if active.legacy}
      <Card.Root>
        <h3 class="font-display text-xl">{active.name} больше не поддерживается</h3>
        <p>Вставьте конфиг AmneziaWG и переключитесь. Сайты, фильтр и режим сохранятся, а при сбое {active.name} вернётся сам.</p>
        <Field label={target.confLabel}>
          <Textarea bind:value={switchConfs.awg} rows="4" class="font-mono" disabled={busy} placeholder={target.placeholder} />
          <ConfCheck id={target.id} text={switchConfs.awg} />
        </Field>
        <FileButton accept=".conf,text/plain" onchange={(e) => onSwitchFile(e, 'awg')} disabled={busy}>Загрузить .conf</FileButton>
        <Button size="lg" disabled={busy || !switchConfs.awg.trim()} onclick={() => switchTo(target)}>
          {switchPhase === 'running' ? 'Переключаю…' : `Переключиться на ${target.name}`}
        </Button>
        {#if switchPhase === 'running'}<p class="flex items-center gap-2"><Spinner /> Поднимаю {protocolInfo(switchTarget).name}…</p>{/if}
      </Card.Root>
    {/if}
    {@render actionNote('switch')}
    {#if switchLog && switchPhase !== 'idle'}
      <details open={switchPhase === 'fail'}>
        <summary class="min-h-11 cursor-pointer text-sm text-muted-foreground">Журнал переключения</summary>
        <LogView text={switchLog} class="mt-2" />
      </details>
    {/if}

    {#await import('../components/Servers.svelte') then { default: Servers }}
      <Servers {loggedIn} shown={view === 'server'} protocol={s.protocol} healthy={s.tunnel_health === 'up' && !s.paused} onDenied={askLogin}
               onChanged={() => { refresh(); loadServerName(); }} />
    {/await}

    {#if !active.legacy}
      <Card.Root variant="flush">
        <DetailsGroup id="tunnel-group" bind:open={tunnelOpen} icon={KeyRound}
                      summary="Заменить конфиг подключённого сервера" description="Не ответит — прежний вернётся сам">
          <Field label={active.confLabel}>
            <Textarea bind:value={replaceConf} rows="5" class="font-mono" disabled={busy} placeholder={active.placeholder} />
            <ConfCheck id={active.id} text={replaceConf} />
          </Field>
          {#if active.file}<FileButton accept=".conf,text/plain" onchange={onReplaceFile} disabled={busy}>Загрузить .conf</FileButton>{/if}
          <Button disabled={busy || replaceConf.trim().length === 0} onclick={replaceTunnel}>
            {replacePhase === 'running' ? 'Применяю…' : 'Заменить конфиг'}
          </Button>
          {#if replacePhase === 'running'}
            <p class="flex items-center gap-2"><Spinner /> Применяю новый конфиг — при сбое прежний вернётся автоматически.</p>
          {/if}
          {@render actionNote('replace')}
          {#if replaceLog && replacePhase !== 'idle'}
            <details open={replacePhase === 'fail'}>
              <summary class="min-h-11 cursor-pointer text-sm text-muted-foreground">Журнал замены</summary>
              <LogView text={replaceLog} class="mt-2" />
            </details>
          {/if}
        </DetailsGroup>
      </Card.Root>
    {/if}
  </div>
  {/if}

  {#if !s}
    {#if !error}<Card.Root><Skeleton class="h-8 w-2/3" /><Skeleton class="h-4 w-1/2" /></Card.Root>{/if}
  {:else if view === 'home'}
    <h2 class="sr-only">Состояние</h2>
    {#if !error}
      <Hero kind={kind === 'none' ? 'paused' : kind} {travel} view={hero}>
        {#if kind === 'down' || kind === 'dns'}
          <Button variant="hero" size="lg" class="mt-2" disabled={busy} onclick={() => repair('home')}><Wrench />Починить</Button>
        {:else if kind === 'offline'}
          <Button variant="hero" size="lg" class="mt-2" href="#internet">Подключить интернет</Button>
        {:else if kind === 'fixing'}
          <Button variant="hero" size="lg" class="mt-2" disabled><Spinner />Подождите немного</Button>
        {:else if kind === 'paused'}
          <Button size="lg" class="mt-2" disabled={busy} onclick={resumeProtection}><ShieldCheck />Включить защиту</Button>
        {:else if kind === 'none'}
          <Button size="lg" class="mt-2" disabled={busy} onclick={() => reinstall('home')}>Настроить</Button>
        {/if}
      </Hero>
    {/if}
    {@render actionNote('home')}
    {#if repairFailed && kind === 'down' && !active.legacy}
      <Button variant="card" size="lg" href="#server">Выбрать другой сервер</Button>
    {/if}
    {#if active.legacy}
      <p class="px-1 text-muted-foreground">{active.name} больше не поддерживается: сменить его сервер нельзя.</p>
      <Button variant="card" size="lg" href="#server">Перейти на AmneziaWG</Button>
    {/if}
    {#if kind === 'down'}
      <Button variant="card" size="lg" disabled={busy} onclick={pauseProtection}>Включить интернет без VPN</Button>
      <p class="px-1 text-sm text-muted-foreground">Если починить не вышло, а интернет нужен сейчас. Трафик пойдёт напрямую.</p>
    {/if}

    {#if kind !== 'none'}
    <div role="group" aria-label="Режим работы" class="grid grid-cols-2 gap-1 rounded-2xl border border-border bg-card p-1">
      {#each [['home', 'Дома', House], ['travel', 'В поездке', Plane]] as [mode, label, Icon]}
        {@const on = travel === (mode === 'travel')}
        <button type="button" aria-pressed={on} disabled={busy} onclick={() => !on && setMode(mode)}
                class="flex min-h-12 cursor-pointer items-center justify-center gap-2 rounded-xl font-semibold transition-colors disabled:cursor-default {on ? 'bg-primary text-primary-foreground' : 'text-muted-foreground'}">
          <Icon class="size-5" />{label}
        </button>
      {/each}
    </div>
    <p class="px-1 text-sm text-muted-foreground">
      {kind === 'paused' ? 'Туннель закрыт: всё едет по дороге, мимо VPN.'
        : travel ? 'Всё едет поездом, через VPN. Дорога закрыта.' : 'Поезд — это VPN, машинка — сайты напрямую.'}
    </p>

    <div class="grid grid-cols-2 gap-3">
      <Tile href="#server" tone="sky" label="Сервер" value={serverName || active.name} hint={kind === 'down' || kind === 'offline' ? 'не отвечает' : kind === 'paused' ? 'выключен' : 'на связи'}>
        {#snippet icon()}<Flag name={serverName} />{/snippet}
      </Tile>
      <Tile href="#sites" tone="sun" label="Напрямую"
            value={travel ? 'Выключено' : s.direct_domains ? `${s.direct_domains} ${addressWord(s.direct_domains)}` : 'Пусто'}
            hint={travel ? 'в поездке всё через VPN' : s.direct_domains ? 'мимо VPN' : 'добавить свои сайты'}>
        {#snippet icon()}<Sticker kind="car" />{/snippet}
      </Tile>
      <Tile href="#filter" tone="rose" label="Фильтр" value={provider?.name ?? 'Не выбран'} hint={provider?.description ?? ''}>
        {#snippet icon()}<Sticker kind="shield" />{/snippet}
      </Tile>
      {#if s.uplink}
        {@const net = uplinkView(s.uplink)}
        <Tile href="#internet" tone="sky" label="Интернет" value={net.value} hint={net.hint}>
          {#snippet icon()}<Sticker kind="globe" />{/snippet}
        </Tile>
      {/if}
    </div>
    {/if}

    {#if s.forced?.length > 0}
      <p class="px-1 text-sm text-muted-foreground">Роутер слабее рекомендуемого ({s.forced.map((f) => FORCED_LABELS[f] ?? f).join(', ')}):
        работает, но стабильность не гарантируется.</p>
    {/if}
  {:else if view === 'sites'}
    {@render pageTitle('Сайты напрямую', true)}
    <Sites {loggedIn} {travel} imported={s.imported_domains} onDenied={askLogin} onChanged={refresh} />
  {:else if view === 'internet'}
    {@render pageTitle('Интернет', true)}
    {#await import('../components/Uplink.svelte') then { default: Uplink }}
      <Uplink uplink={s.uplink} onDenied={askLogin} onChanged={refresh} />
    {/await}
  {:else if view === 'filter'}
    {@render pageTitle('Фильтр', true)}
    <div role="radiogroup" aria-label="Фильтр" class="flex flex-col gap-3">
      {#each s.dns_providers ?? [] as p (p.id)}
        <RadioCard bind:group={providerSel} value={p.id} disabled={busy} onchange={(e) => pickProvider(e.target, p.id)}>
          <span class="block font-display text-xl">{p.name}</span>{p.description}
        </RadioCard>
      {/each}
    </div>
    {@render actionNote('dns')}
    <p class="px-1 text-sm text-muted-foreground">Работает на всех устройствах в вашей сети. Рекламу внутри самих приложений убирает не всегда.</p>
  {:else if view === 'settings'}
    {@render pageTitle('Настройки')}
    {#if !loggedIn}<LoginGate text="Чтобы менять настройки, введите пароль роутера." onLogin={() => askLogin()} />{/if}
    <Card.Root variant="flush">
      {#if s.wireless_present}
        <Item.Root class="rounded-none">
          <Item.Media variant="icon"><Wifi /></Item.Media>
          <Item.Content>
            <Item.Title class="text-base font-semibold">Wi-Fi</Item.Title>
            <Item.Description>{s.ssid || 'имя не задано'}</Item.Description>
          </Item.Content>
        </Item.Root>
      {/if}
      <Item.Root class="rounded-none">
        <Item.Media variant="icon"><RotateCcw /></Item.Media>
        <Item.Content>
          <Item.Title class="text-base font-semibold">Мастер настройки</Item.Title>
          <Item.Description>Пройти заново. Текущая настройка работает до конца установки.</Item.Description>
        </Item.Content>
        <Item.Footer><Button variant="outline" disabled={busy} onclick={() => reinstall('danger')}>Настроить заново</Button></Item.Footer>
      </Item.Root>
      {#if loggedIn}
        <Item.Root class="rounded-none">
          <Item.Media variant="icon"><LogOut /></Item.Media>
          <Item.Content>
            <Item.Title class="text-base font-semibold">Вход выполнен</Item.Title>
            <Item.Description>На чужом устройстве выйдите после настройки.</Item.Description>
          </Item.Content>
          <Item.Footer><Button variant="outline" onclick={doLogout}>Выйти</Button></Item.Footer>
        </Item.Root>
      {/if}
      <Item.Root class="rounded-none">
        <Item.Media variant="icon"><Heart /></Item.Media>
        <Item.Content>
          <Item.Title class="text-base font-semibold">Угостить апельсином</Item.Title>
          <Item.Description>cheburnet бесплатный, его делает один человек.</Item.Description>
        </Item.Content>
        <Item.Footer>
          <Button variant="outline" href={SUPPORT.donateUrl} target="_blank" rel="noreferrer">Поддержать</Button>
          <Button variant="ghost" href={SUPPORT.page} target="_blank" rel="noreferrer">Звезда на GitHub</Button>
        </Item.Footer>
      </Item.Root>
      <DetailsGroup id="danger-group" bind:open={dangerOpen} tone="danger" icon={TriangleAlert}
                    summary="Сбросить cheburnet" description="VPN и правила снимутся, Wi-Fi останется">
        {#if !resetArmed}
          <Button variant="destructive-outline" disabled={busy} onclick={() => (resetArmed = true)}>Сбросить настройку cheburnet…</Button>
        {:else}
          <p class="text-destructive">Роутер вернётся к обычной маршрутизации — весь трафик пойдёт напрямую, без VPN.</p>
          <ul class="list-disc pl-5 text-sm">
            <li><strong>Снимется:</strong> туннель, разделение трафика, шифрованный DNS, фильтрация.</li>
            <li><strong>Останется:</strong> программа и эта панель, Wi-Fi, пароль роутера.</li>
          </ul>
          <p class="text-sm text-muted-foreground">Настроить заново можно сразу отсюда. Удалить полностью —
            <Kbd>apk del cheburnet</Kbd> по SSH.</p>
          <Field label="Введите слово RESET для подтверждения">
            <Input type="text" bind:value={resetWord} placeholder="RESET" />
          </Field>
          <div class="flex flex-wrap gap-3">
            <Button variant="outline" class="min-w-35 flex-1" disabled={busy}
                    onclick={() => { resetArmed = false; resetWord = ''; }}>Отмена</Button>
            <Button variant="destructive" class="min-w-35 flex-1" disabled={busy || !resetOk} onclick={factoryReset}>Подтвердить сброс</Button>
          </div>
        {/if}
        {#if resetPhase === 'running'}
          <p class="flex items-center gap-2"><Spinner /> Снимаю конфигурацию — роутер на несколько секунд перезапустит сеть.</p>
        {/if}
        {#if resetPhase === 'ok'}
          {#if resetToken}
            <p class="font-semibold text-success">Можно настраивать заново:
              <a href="?token={encodeURIComponent(resetToken)}">открыть мастер настройки</a>.</p>
          {:else}
            <p class="text-sm text-muted-foreground">Чтобы настроить заново, запустите команду установки по SSH —
              она напечатает новую ссылку на мастер.</p>
          {/if}
        {/if}
      </DetailsGroup>
    </Card.Root>
    {@render actionNote('danger')}
  {:else if view === 'help'}
    {@render pageTitle('Помощь')}
    <Card.Root>
      <h3 class="font-display text-xl">Не открывается сайт?</h3>
      <p>Узнайте, идёт он через VPN или напрямую, и поменяйте путь.</p>
      <Button size="lg" href="#sites"><Search />Проверить сайт</Button>
    </Card.Root>
    <Card.Root>
      <h3 class="font-display text-xl">Интернет работает плохо?</h3>
      <p>Роутер проверит туннель и DNS и перезапустит то, что остановилось.</p>
      <Button variant="outline" size="lg" disabled={busy} onclick={() => repair('repair')}>
        {#if repairing}<Spinner />{repairStep}{:else}<Stethoscope />Проверить роутер{/if}
      </Button>
      {@render actionNote('repair')}
    </Card.Root>
    <Card.Root>
      <h3 class="font-display text-xl">Спросить автора</h3>
      <p>Соберите отчёт и отправьте в Telegram: <a href={SUPPORT.telegramUrl} target="_blank" rel="noreferrer">{SUPPORT.telegram}</a>.
        Пароли и ключи из него вырезаются, вы увидите текст до отправки.</p>
      <Button variant="outline" size="lg" disabled={busy || diagPhase === 'running'} onclick={collectDiagnostics}>
        {#if diagPhase === 'running'}<Spinner />Собираю…{:else}Собрать отчёт{/if}
      </Button>
      {@render actionNote('support')}
      {#if diagPhase === 'ok'}
        <Button size="lg" onclick={downloadDiagnostics}>Скачать файл</Button>
        <p class="text-sm text-muted-foreground">
          {#if diagRemoved.length > 0}
            Вырезано: {diagRemoved.join('; ')}. Адрес сервера оставлен — без него причину не найти.
          {:else}
            Секретов известных форм не нашлось. Всё равно пролистайте текст перед отправкой.
          {/if}
        </p>
        <LogView text={diagText} />
      {/if}
    </Card.Root>
    <details class="rounded-3xl bg-card px-5 py-2 shadow-card">
      <summary class="min-h-12 cursor-pointer font-semibold">Подробности</summary>
      <div class="flex flex-col gap-4 pb-4">
        <StatusList>
          <StatusRow label="Туннель ({active.name})" tone={s.tunnel_health === 'up' ? 'ok' : 'bad'} value={tunnelRowText(s)} />
          <StatusRow label="DNS" tone={s.dns_up ? 'ok' : 'bad'} value={s.dns_up ? 'работает' : 'остановлен'} />
          <StatusRow label="Шифрованный DNS" tone={s.doh_up ? 'ok' : 'bad'} value={s.doh_up ? 'работает' : 'остановлен'} />
          <StatusRow label="Адресов напрямую" value={s.direct_domains} />
          <StatusRow label="Готовый список" value={s.direct_list_loaded ? `${s.imported_domains} ${addressWord(s.imported_domains)}` : 'не загружен'} />
        </StatusList>
        <div role="group" aria-label="Перезапустить" class="flex flex-wrap gap-2">
          {#each [['vpn', 'Туннель'], ['dns', 'DNS'], ['doh', 'Шифрованный DNS']] as [service, label]}
            <Button variant="outline" disabled={busy} onclick={() => restart(service, label)}>{label}</Button>
          {/each}
        </div>
        {@render actionNote('restart')}
      </div>
    </details>
  {/if}
</div>

<nav aria-label="Разделы" class="fixed inset-x-0 bottom-0 z-10 border-t border-border bg-card pb-[env(safe-area-inset-bottom)]">
  <div class="mx-auto grid max-w-xl grid-cols-3 px-3 py-1.5">
    {#each [['home', 'Главная', House], ['settings', 'Настройки', Settings2], ['help', 'Помощь', LifeBuoy]] as [id, label, Icon]}
      {@const on = view === id || (id === 'home' && !['settings', 'help'].includes(view))}
      <a href="#{id}" aria-current={on ? 'page' : undefined}
         class="flex min-h-13 flex-col items-center justify-center gap-0.5 rounded-xl text-[0.8rem] no-underline {on ? 'font-bold text-foreground' : 'text-muted-foreground'}">
        <Icon class="size-5.5" />{label}
      </a>
    {/each}
  </div>
</nav>

<Modal bind:open={loginOpen}>
  <h3 class="font-display text-xl">Вход в управление</h3>
  <p class="text-sm text-muted-foreground">Пароль администратора роутера (root) — тот, что задан при установке.</p>
  <Field label="Пароль">
    <Input
      type="password"
      bind:el={loginInput}
      bind:value={loginPass}
      autocomplete="current-password"
      onkeydown={(e) => e.key === 'Enter' && doLogin()}
    />
  </Field>
  {#if loginError}<p class="text-destructive">{loginError}</p>{/if}
  <div class="flex flex-wrap gap-3">
    <Button variant="outline" class="flex-1" onclick={() => (loginOpen = false)}>Отмена</Button>
    <Button class="flex-1" disabled={loginPass.length === 0} onclick={doLogin}>Войти</Button>
  </div>
</Modal>
