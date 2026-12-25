<script>
  import { onDestroy } from 'svelte';
  import { cheburnet, isAccessDenied } from '../ubus.js';
  import { checkConf, confProtocol, componentFail, protocolInfo, moveProfile, lastSwitchText, isSubscription, subscriptionFail } from '../logic.js';
  import { plainName } from '../panel.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import Textarea from '$lib/components/ui/textarea/textarea.svelte';
  import Checkbox from '$lib/components/ui/checkbox/checkbox.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';
  import ConfCheck from '$lib/components/ConfCheck.svelte';
  import FileButton from '$lib/components/FileButton.svelte';
  import LoginGate from './panel/LoginGate.svelte';
  import Flag from './panel/Flag.svelte';
  import ArrowUp from '@lucide/svelte/icons/arrow-up';
  import ArrowDown from '@lucide/svelte/icons/arrow-down';
  import Plus from '@lucide/svelte/icons/plus';
  let { loggedIn, shown, protocol, healthy, onDenied, onChanged } = $props();

  let list = $state(null);
  let loadError = $state('');
  let busy = $state(false);
  let note = $state('');
  let switching = $state('');
  let timer = null;

  let adding = $state(false);
  let newName = $state('');
  let newConf = $state('');
  let editId = $state('');
  let editName = $state('');
  let editConf = $state('');

  const SUBSCRIPTION = 'subscription';
  const nowSec = () => Math.floor(Date.now() / 1000);
  const nameOf = (id) => plainName(list?.profiles.find((p) => p.id === id)?.name ?? '');
  const subscribing = $derived(isSubscription(newConf));

  async function load() {
    try {
      list = await cheburnet('list_profiles');
      loadError = '';
    } catch (e) {
      if (isAccessDenied(e)) onDenied(load);
      else loadError = e.message;
    }
  }
  async function act(fn, ok = '', again = () => act(fn, ok)) {
    busy = true;
    note = '';
    try {
      list = await fn();
      note = ok;
      return true;
    } catch (e) {
      if (isAccessDenied(e)) onDenied(again);
      else note = e.message;
      return false;
    } finally {
      busy = false;
    }
  }

  async function readFile(e, set) {
    const f = e.target.files?.[0];
    if (f) set(await f.text());
  }

  const loadServers = (method, args) => startSwitch(SUBSCRIPTION, () => cheburnet(method, args), () => loadServers(method, args));

  function dropSubscription() {
    if (!confirm('Удалить подписку? Её серверы сотрутся с роутера, останется только подключённый.')) return;
    act(() => cheburnet('delete_subscription'), 'Подписка удалена.');
  }

  async function addProfile() {
    if (subscribing) {
      if (await loadServers('set_subscription', { url: newConf.trim() })) { adding = false; newName = ''; }
      return;
    }
    const bad = checkConf(confProtocol(newConf), newConf);
    if (bad) { note = bad; return; }
    const name = newName.trim();
    if (await act(() => cheburnet('add_profile', { name, conf: newConf.trim() + '\n' }), `Сервер «${name}» сохранён.`, addProfile)) {
      adding = false; newName = ''; newConf = '';
    }
  }

  function openEdit(p) {
    editId = editId === p.id ? '' : p.id;
    editName = p.name;
    editConf = '';
  }

  async function saveEdit(id) {
    const p = list.profiles.find((q) => q.id === id);
    const again = () => saveEdit(id);
    if (editName.trim() !== p.name &&
        !(await act(() => cheburnet('rename_profile', { id: p.id, name: editName.trim() }), 'Название сохранено.', again)))
      return;
    if (editConf.trim()) {
      const bad = checkConf(p.protocol, editConf);
      if (bad) { note = bad; return; }
      if (p.active) {
        if (!(await startSwitch(p.id, () => cheburnet('update_profile_conf', { id: p.id, conf: editConf.trim() + '\n' }), again))) return;
      } else if (!(await act(() => cheburnet('update_profile_conf', { id: p.id, conf: editConf.trim() + '\n' }), 'Конфиг заменён.', again))) {
        return;
      }
    }
    editId = '';
  }

  function remove(p) {
    if (!confirm(`Удалить сервер «${plainName(p.name)}»? Его конфиг будет стёрт с роутера.`)) return;
    act(() => cheburnet('delete_profile', { id: p.id }), `Сервер «${plainName(p.name)}» удалён.`);
  }

  function move(p, delta) {
    const ids = moveProfile(list.profiles.map((q) => q.id), p.id, delta);
    act(() => cheburnet('order_profiles', { ids }));
  }
  async function setAuto(el) {
    const enabled = el.checked;
    const ok = await act(() => cheburnet('set_failover', { enabled }),
      enabled ? 'Автосмена включена.' : 'Автосмена выключена — сервер меняете только вы.');
    if (!ok) el.checked = !enabled;
  }
  const PROTOCOLS = ['awg', 'vless'];
  const both = $derived(PROTOCOLS.every((id) => list?.profiles.some((p) => p.protocol === id)));
  let checking = $state('');

  async function switchProtocol(id) {
    const name = protocolInfo(id).name, again = () => switchProtocol(id);
    const candidates = list.profiles.filter((p) => p.protocol === id).sort((a, b) => b.used - a.used);
    busy = true;
    note = '';
    let found = null;
    try {
      for (const p of candidates) {
        checking = p.id;
        const { alive } = await cheburnet('check_profile', { id: p.id });
        if (alive !== false) { found = p; break; }
      }
      if (!found) note = `Ни один сервер ${name} не отвечает. Остаёмся на прежнем.`;
    } catch (e) {
      if (isAccessDenied(e)) onDenied(again);
      else note = e.message;
    } finally {
      checking = '';
      busy = false;
    }
    if (found) await startSwitch(found.id, () => cheburnet('activate_profile', { id: found.id }), again);
  }

  async function setOpen(el) {
    const enabled = el.checked;
    const ok = await act(() => cheburnet('set_open_fallback', { enabled }),
      enabled ? 'Если VPN пропадёт, интернет останется, но без защиты.' : 'Без VPN интернет не пойдёт: мимо туннеля ничего не уйдёт.');
    if (!ok) el.checked = !enabled;
  }

  async function startSwitch(id, call, again = () => startSwitch(id, call)) {
    busy = true;
    note = '';
    switching = id;
    try {
      await call();
      timer = setInterval(poll, 2000);
      return true;
    } catch (e) {
      busy = false;
      switching = '';
      if (isAccessDenied(e)) onDenied(again);
      else note = e.message;
      return false;
    }
  }

  async function poll() {
    try {
      const p = await cheburnet('install_progress');
      if (!p.done) return;
      clearInterval(timer); timer = null;
      const name = nameOf(switching), fetched = switching === SUBSCRIPTION;
      if (fetched && p.result === 'ok') newConf = '';
      note = fetched
        ? p.result === 'ok' ? 'Список серверов обновлён.' : `${subscriptionFail(p.reason) || 'Подписка не загрузилась'}. Серверы остались прежними.`
        : p.result === 'ok'
        ? `Подключён «${name}» — трафик идёт через него.`
        : componentFail(p.reason) || `Сервер «${name}» не ответил — прежний подключён обратно. Проверьте, что конфиг свежий и сервер жив.`;
      busy = false;
      switching = '';
      await load();
      onChanged();
    } catch (e) {
      if (!isAccessDenied(e)) return;
      clearInterval(timer); timer = null;
      busy = false;
      switching = '';
      note = 'Нужен вход: переключение на роутере доработает само.';
      onDenied(load);
    }
  }

  $effect(() => { if (loggedIn && shown) load(); });
  onDestroy(() => { if (timer) clearInterval(timer); });
</script>

{#if !loggedIn}
  <LoginGate text="Сохранённые серверы открываются по паролю роутера." onLogin={() => onDenied()} />
{:else if loadError}
  <div class="flex flex-col gap-3 rounded-3xl bg-card p-5 shadow-card">
    <p class="text-destructive">Не удалось загрузить список серверов: {loadError}</p>
    <Button variant="outline" onclick={load}>Повторить</Button>
  </div>
{:else if !list}
  <p class="flex items-center gap-2 text-muted-foreground"><Spinner /> Загружаю список серверов…</p>
{:else}
  {#if both && !protocolInfo(protocol).legacy}
    <div role="group" aria-label="Способ подключения" class="grid grid-cols-2 gap-1 rounded-2xl border border-border bg-card p-1">
      {#each PROTOCOLS as id (id)}
        <button type="button" aria-pressed={protocol === id} disabled={busy} onclick={() => protocol !== id && switchProtocol(id)}
                class="flex min-h-12 cursor-pointer items-center justify-center gap-2 rounded-xl font-semibold disabled:cursor-default {protocol === id ? 'bg-primary text-primary-foreground' : 'text-muted-foreground'}">
          {protocolInfo(id).name}
        </button>
      {/each}
    </div>
    <p class="flex items-center gap-2 px-1 text-sm text-muted-foreground" role="status">
      {#if checking}<Spinner /> Ищу рабочий сервер: {nameOf(checking)}…{:else}Нажмите другой способ: роутер сам найдёт рабочий сервер.{/if}
    </p>
  {/if}
  {#if list.profiles.length === 0}
    <p class="rounded-3xl bg-card p-5 shadow-card">Сохранённых серверов пока нет.
      {#if !protocolInfo(protocol).legacy}Текущий появится здесь после следующей замены конфига — или добавьте его кнопкой ниже.{/if}</p>
  {:else}
    <ol data-slot="profiles" class="flex flex-col gap-3">
      {#each list.profiles as p, i (p.id)}
        <li class="rounded-3xl p-4 pb-5 shadow-card {p.active ? 'bg-tile-sun' : 'bg-card'}">
          <div class="flex items-center gap-3">
            <Flag name={p.name} />
            <div class="min-w-0 flex-1">
              <p class="font-display text-xl leading-tight wrap-anywhere">{plainName(p.name)}</p>
              <p class="text-sm">
                {protocolInfo(p.protocol).name} ·
                {#if switching === p.id}<span class="inline-flex items-center gap-1.5"><Spinner /> {p.protocol === protocol ? 'Проверяю…' : 'Меняю протокол, до 3 минут…'}</span>
                {:else if p.active}<span>{healthy ? 'Подключён' : 'Не отвечает'}</span>
                {:else}<span>{list.auto && p.id === list.home ? 'Не отвечал, вернусь, когда оживёт' : 'В запасе'}</span>{/if}
              </p>
            </div>
            {#if list.profiles.length > 1}
              <div class="flex shrink-0">
                <Button variant="ghost" size="icon" aria-label="Выше по приоритету" disabled={busy || i === 0} onclick={() => move(p, -1)}><ArrowUp /></Button>
                <Button variant="ghost" size="icon" aria-label="Ниже по приоритету" disabled={busy || i === list.profiles.length - 1} onclick={() => move(p, 1)}><ArrowDown /></Button>
              </div>
            {/if}
          </div>
          <div class="mt-3 flex flex-wrap gap-2">
            {#if !p.active}
              <Button disabled={busy} onclick={() => startSwitch(p.id, () => cheburnet('activate_profile', { id: p.id }))}>Подключить</Button>
            {/if}
            <Button variant="outline" disabled={busy} onclick={() => openEdit(p)}>Изменить</Button>
            {#if !p.active}
              <Button variant="danger" disabled={busy} onclick={() => remove(p)}>Удалить</Button>
            {/if}
          </div>
          {#if editId === p.id}
            <div class="mt-4 flex flex-col gap-3">
              <Field label="Название"><Input bind:value={editName} maxlength="32" disabled={busy} /></Field>
              <Field label="Новый конфиг" optional hint={p.active ? 'Сервер подключён: новый конфиг проверим на живом туннеле, не ответит — останется прежний.' : ''}>
                <Textarea bind:value={editConf} rows="4" class="font-mono" disabled={busy} placeholder={protocolInfo(p.protocol).placeholder} />
                {#if editConf.trim()}<ConfCheck id={p.protocol} text={editConf} />{/if}
              </Field>
              {#if protocolInfo(p.protocol).file}<FileButton accept=".conf,text/plain" disabled={busy} onchange={(e) => readFile(e, (t) => (editConf = t))}>Загрузить .conf</FileButton>{/if}
              <Button disabled={busy || !editName.trim()} onclick={() => saveEdit(p.id)}>Сохранить</Button>
            </div>
          {/if}
        </li>
      {/each}
    </ol>
  {/if}

  {#if note}<p data-slot="action-note" role="status" class="rounded-2xl bg-primary px-4 py-3 text-primary-foreground">{note}</p>{/if}

  {#if lastSwitchText(list.last_switch, nowSec())}
    <p class="px-1 text-sm text-muted-foreground">{lastSwitchText(list.last_switch, nowSec())}</p>
  {/if}

  {#if list.profiles.length >= 2}
    <label class="flex cursor-pointer items-start gap-3 rounded-3xl bg-tile-sky p-5 pb-6 shadow-card">
      <span class="flex-1"><strong>Переключаться самому</strong>
        <span class="block text-sm">Сервер молчит несколько минут — роутер подключит следующий рабочий,
          а когда прежний оживёт, вернётся на него.</span></span>
      <Checkbox checked={list.auto} disabled={busy} onchange={(e) => setAuto(e.currentTarget)} />
    </label>
  {/if}

  {#if list.profiles.length && !protocolInfo(protocol).legacy}
    <label class="flex cursor-pointer items-start gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
      <span class="flex-1"><strong>Не отключать интернет, если VPN недоступен</strong>
        <span class="block text-sm text-muted-foreground">Не ответит ни один сервер — сайты откроются напрямую, и провайдер увидит, куда вы заходите.
          VPN оживёт — защита включится сама. В режиме «В поездке» не действует.</span></span>
      <Checkbox checked={list.open} disabled={busy} onchange={(e) => setOpen(e.currentTarget)} />
    </label>
  {/if}

  {#if switching === SUBSCRIPTION}<p class="flex items-center gap-2 px-1"><Spinner /> Скачиваю список серверов…</p>{/if}

  {#if list.subscription}
    <div data-slot="subscription" class="flex flex-col gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
      <p><strong>Подписка {list.subscription.host}.</strong> Список серверов обновляется сам раз в сутки.</p>
      <div class="flex flex-wrap gap-2">
        <Button variant="outline" disabled={busy} onclick={() => loadServers('refresh_subscription', {})}>Обновить сейчас</Button>
        <Button variant="danger" disabled={busy} onclick={dropSubscription}>Удалить подписку</Button>
      </div>
    </div>
  {/if}

  {#if adding}
    <div class="flex flex-col gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
      {#if !subscribing}<Field label="Название" hint="Страна или город сервера: по ним подберётся флаг."><Input bind:value={newName} maxlength="32" disabled={busy} /></Field>{/if}
      <Field label="Конфиг, ссылка или подписка">
        <Textarea bind:value={newConf} rows="5" class="font-mono" disabled={busy} placeholder={'[Interface]…\nили vless://…\nили https://…'} />
        {#if subscribing}
          <span class="mt-1.5 block text-sm text-muted-foreground">Это подписка: роутер скачает все её серверы и будет обновлять их сам.{#if list.subscription} Она заменит нынешнюю.{/if}</span>
        {:else}
          <ConfCheck id={confProtocol(newConf)} text={newConf} hint="AmneziaWG — файл .conf, VLESS — ссылка vless:// или подписка https://. Определится само." />
        {/if}
      </Field>
      <FileButton accept=".conf,text/plain" disabled={busy} onchange={(e) => readFile(e, (t) => (newConf = t))}>Загрузить .conf</FileButton>
      <div class="flex gap-2">
        <Button class="flex-1" disabled={busy || !newConf.trim() || (!subscribing && !newName.trim())} onclick={addProfile}>{subscribing ? 'Добавить подписку' : 'Сохранить сервер'}</Button>
        <Button variant="outline" disabled={busy} onclick={() => (adding = false)}>Отмена</Button>
      </div>
    </div>
  {:else if list.profiles.length < list.max}
    <Button variant="card" size="lg" disabled={busy} onclick={() => (adding = true)}><Plus />Добавить сервер</Button>
  {:else}
    <p class="px-1 text-sm text-muted-foreground">Сохранено максимум — {list.max} серверов. Чтобы добавить новый, удалите лишний.</p>
  {/if}
{/if}
