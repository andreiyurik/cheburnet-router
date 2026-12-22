<script>
  import { onDestroy } from 'svelte';
  import { cheburnet, isAccessDenied } from '../ubus.js';
  import { checkConf, moveProfile, lastSwitchText } from '../logic.js';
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

  const nowSec = () => Math.floor(Date.now() / 1000);
  const nameOf = (id) => list?.profiles.find((p) => p.id === id)?.name ?? '';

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

  async function addProfile() {
    const bad = checkConf('awg', newConf);
    if (bad) { note = bad; return; }
    const name = newName.trim();
    if (await act(() => cheburnet('add_profile', { name, awg_conf: newConf.trim() + '\n' }), `Сервер «${name}» сохранён.`, addProfile)) {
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
      const bad = checkConf('awg', editConf);
      if (bad) { note = bad; return; }
      if (p.active) {
        if (!(await startSwitch(p.id, () => cheburnet('update_profile_conf', { id: p.id, awg_conf: editConf.trim() + '\n' }), again))) return;
      } else if (!(await act(() => cheburnet('update_profile_conf', { id: p.id, awg_conf: editConf.trim() + '\n' }), 'Конфиг заменён.', again))) {
        return;
      }
    }
    editId = '';
  }

  function remove(p) {
    if (!confirm(`Удалить сервер «${p.name}»? Его конфиг будет стёрт с роутера.`)) return;
    act(() => cheburnet('delete_profile', { id: p.id }), `Сервер «${p.name}» удалён.`);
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
      const name = nameOf(switching);
      note = p.result === 'ok'
        ? `Подключён «${name}» — трафик идёт через него.`
        : `Сервер «${name}» не ответил — прежний подключён обратно. Проверьте, что конфиг свежий и сервер жив.`;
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
  {#if list.profiles.length === 0}
    <p class="rounded-3xl bg-card p-5 shadow-card">Сохранённых серверов пока нет.
      {#if protocol === 'awg'}Текущий появится здесь после следующей замены конфига — или добавьте его кнопкой ниже.{/if}</p>
  {:else}
    <ol data-slot="profiles" class="flex flex-col gap-3">
      {#each list.profiles as p, i (p.id)}
        <li class="rounded-3xl p-4 pb-5 shadow-card {p.active ? 'bg-tile-sun' : 'bg-card'}">
          <div class="flex items-center gap-3">
            <Flag name={p.name} />
            <div class="min-w-0 flex-1">
              <p class="font-display text-xl leading-tight wrap-anywhere">{p.name}</p>
              <p class="text-sm">
                {#if switching === p.id}<span class="flex items-center gap-1.5"><Spinner /> Проверяю…</span>
                {:else if p.active}{healthy ? 'Подключён' : 'Не отвечает'}
                {:else}В запасе{/if}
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
                <Textarea bind:value={editConf} rows="4" class="font-mono" disabled={busy} placeholder="[Interface]…" />
                {#if editConf.trim()}<ConfCheck id="awg" text={editConf} />{/if}
              </Field>
              <FileButton accept=".conf,text/plain" disabled={busy} onchange={(e) => readFile(e, (t) => (editConf = t))}>Загрузить .conf</FileButton>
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
        <span class="block text-sm">Если сервер молчит 15 минут, роутер подключит следующий по списку.
          Пропал сам домашний интернет — ничего не трогает.</span></span>
      <Checkbox checked={list.auto} disabled={busy} onchange={(e) => setAuto(e.currentTarget)} />
    </label>
  {/if}

  {#if adding}
    <div class="flex flex-col gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
      <Field label="Название" hint="Страна или город сервера: по ним подберётся флаг."><Input bind:value={newName} maxlength="32" disabled={busy} /></Field>
      <Field label="Конфиг AmneziaWG">
        <Textarea bind:value={newConf} rows="5" class="font-mono" disabled={busy} placeholder="[Interface]…" />
        <ConfCheck id="awg" text={newConf} />
      </Field>
      <FileButton accept=".conf,text/plain" disabled={busy} onchange={(e) => readFile(e, (t) => (newConf = t))}>Загрузить .conf</FileButton>
      <div class="flex gap-2">
        <Button class="flex-1" disabled={busy || !newName.trim() || !newConf.trim()} onclick={addProfile}>Сохранить сервер</Button>
        <Button variant="outline" disabled={busy} onclick={() => (adding = false)}>Отмена</Button>
      </div>
    </div>
  {:else if list.profiles.length < list.max}
    <Button variant="card" size="lg" disabled={busy} onclick={() => (adding = true)}><Plus />Добавить сервер</Button>
  {:else}
    <p class="px-1 text-sm text-muted-foreground">Сохранено максимум — {list.max} серверов. Чтобы добавить новый, удалите лишний.</p>
  {/if}
{/if}
