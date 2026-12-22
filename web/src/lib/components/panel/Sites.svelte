<script>
  import { cheburnet, isAccessDenied } from '$lib/ubus.js';
  import { siteFromInput, parseDomainText, displayDomain, matchDirect, isZone, isHugeZone } from '$lib/domains.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import Textarea from '$lib/components/ui/textarea/textarea.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';
  import LoginGate from './LoginGate.svelte';
  import Sticker from './Sticker.svelte';
  import Check from '@lucide/svelte/icons/check';
  import Plus from '@lucide/svelte/icons/plus';
  import X from '@lucide/svelte/icons/x';

  let { loggedIn, travel, imported = 0, onDenied, onChanged } = $props();

  let list = $state(null);
  let loadError = $state('');
  let query = $state('');
  let busy = $state(false);
  let note = $state(null);
  let seenZones = $state([]);
  let bulk = $state('');
  let bulkBase = [];

  const site = $derived(siteFromInput(query));
  const match = $derived(site ? matchDirect(site, list ?? []) : '');
  const zones = $derived([...new Set([...seenZones, ...(list ?? []).filter(isZone)])]);
  const sites = $derived((list ?? []).filter((d) => !isZone(d)));
  const canAdd = $derived(site !== '' && match === '');

  const asText = (domains) => domains.map(displayDomain).join('\n');

  function show(domains, resetBulk = bulk === asText(bulkBase)) {
    list = domains;
    seenZones = [...new Set([...seenZones, ...domains.filter(isZone)])];
    if (!resetBulk) return;
    bulkBase = domains;
    bulk = asText(domains);
  }

  async function fetchList() {
    const r = await cheburnet('get_domains');
    return parseDomainText((r.user_domains ?? []).join('\n')).domains;
  }

  async function load() {
    loadError = '';
    try {
      show(await fetchList());
    } catch (e) {
      if (isAccessDenied(e)) onDenied(load);
      else loadError = e.message;
    }
  }

  async function change(edit, text, undo, resetBulk) {
    busy = true;
    note = null;
    try {
      const before = await fetchList();
      const next = edit(before);
      const r = await cheburnet('set_domains', { domains: next });
      const skipped = r.rejected ?? [];
      show(next.filter((d) => !skipped.includes(d)), resetBulk);
      query = '';
      note = { text, undo: undo && (() => undo(before)) };
      onChanged();
    } catch (e) {
      if (isAccessDenied(e)) onDenied(() => change(edit, text, undo, resetBulk));
      else note = { text: `Не сохранилось: ${e.message}`, bad: true };
    } finally {
      busy = false;
    }
  }

  const without = (d) => (l) => l.filter((x) => x !== d);
  const withSite = (d) => (l) => (l.includes(d) ? l : [...l, d]);

  function add(d) {
    const name = displayDomain(d);
    const what = isZone(d) ? `Вся зона ${name}` : name;
    change(withSite(d), travel ? `${what} в списке: заработает в режиме «Дома».` : `${what} теперь идёт напрямую.`,
      () => change(without(d), `${what}: убрано из списка.`));
  }

  function remove(d) {
    const name = displayDomain(d);
    change(without(d), `${isZone(d) ? 'Зона ' : ''}${name}: убрано из списка.`,
      () => change(withSite(d), `${name} снова в списке.`));
  }

  function saveBulk() {
    const { domains, invalid } = parseDomainText(bulk);
    const removedElsewhere = (d, before) => bulkBase.includes(d) && !before.includes(d);
    const addedElsewhere = (d) => !bulkBase.includes(d) && !domains.includes(d);
    change((before) => [...domains.filter((d) => !removedElsewhere(d, before)), ...before.filter(addedElsewhere)],
      `Список сохранён.${invalid.length ? ` Не похожи на адреса и пропущены: ${invalid.join(', ')}.` : ''}`,
      (before) => change(() => before, 'Прежний список возвращён.'), true);
  }

  async function updateReadyList() {
    busy = true;
    note = null;
    try {
      const r = await cheburnet('update_list');
      note = { text: `Готовый список обновлён, всего адресов напрямую: ${r.direct_domains}.` };
      onChanged();
    } catch (e) {
      if (isAccessDenied(e)) onDenied(updateReadyList);
      else note = { text: `Не обновилось: ${e.message}`, bad: true };
    } finally {
      busy = false;
    }
  }

  $effect(() => {
    if (loggedIn) load();
    else list = null;
  });
</script>

{#if travel}
  <p class="px-1 text-muted-foreground">Сейчас режим «В поездке»: список сохранён, но не действует.</p>
{/if}

{#if !loggedIn}
  <LoginGate text="Список говорит о привычках дома, поэтому он открывается по паролю роутера." onLogin={() => onDenied()} />
{:else if loadError}
  <div class="flex flex-col gap-3 rounded-3xl bg-card p-5 shadow-card">
    <p class="text-destructive">Список не загрузился: {loadError}</p>
    <Button variant="outline" onclick={load}>Повторить</Button>
  </div>
{:else if !list}
  <p class="flex items-center gap-2 text-muted-foreground"><Spinner /> Загружаю список…</p>
{:else}
  <form class="flex flex-col gap-3 rounded-3xl bg-tile-sun p-5 pb-6 shadow-card"
        onsubmit={(e) => { e.preventDefault(); if (canAdd && !busy) add(site); }}>
    <Field label="Какой сайт пустить напрямую?">
      <Input bind:value={query} class="border-transparent bg-card" placeholder="example.com или .org" inputmode="url" enterkeyhint="done" autocomplete="off" />
    </Field>
    <div data-slot="answer" class="flex flex-col gap-3 wrap-anywhere" aria-live="polite">
      {#if !query.trim()}
        <p>Введите адрес, и я скажу, как он открывается.</p>
      {:else if !site}
        <p>Не похоже на адрес сайта. Нужно так: example.com, а для всей зоны .org</p>
      {:else if match}
        <p><strong>{displayDomain(site)}</strong> {travel ? 'в списке: заработает в режиме «Дома».'
          : match === site ? 'уже идёт напрямую.'
          : isZone(match) ? `идёт напрямую: включена вся зона ${displayDomain(match)}`
          : `идёт напрямую: в списке есть ${displayDomain(match)}`}</p>
      {:else}
        {#if isHugeZone(site)}
          <p><strong>Осторожно:</strong> {displayDomain(site)} — огромная зона. Мимо VPN пойдёт очень много сайтов.</p>
        {:else if isZone(site)}
          <p>Это вся зона: напрямую пойдут все сайты, которые кончаются на <strong>{displayDomain(site)}</strong></p>
        {:else}
          <p><strong>{displayDomain(site)}</strong> идёт через VPN{imported > 0 ? ', если его нет в готовом списке' : ''}.</p>
        {/if}
        <Button type="submit" size="lg" disabled={busy}>
          {#if busy}<Spinner />{:else}<Plus />{/if}{isZone(site) ? `Пустить всю зону ${displayDomain(site)}` : 'Пустить напрямую'}
        </Button>
      {/if}
    </div>
  </form>

  {#if note}
    <div data-slot="action-note" role="status" class="flex min-h-13 items-center gap-3 rounded-2xl bg-primary py-2 pr-2 pl-4 text-primary-foreground">
      <p class="min-w-0 flex-1 wrap-anywhere">{note.text}</p>
      {#if note.undo}
        <button type="button" class="min-h-11 cursor-pointer px-3 font-semibold underline underline-offset-3" disabled={busy} onclick={note.undo}>Вернуть</button>
      {/if}
    </div>
  {/if}

  <section class="flex flex-col gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
    <h3 class="font-display text-xl">Целые зоны</h3>
    {#if zones.length}
      <div class="flex flex-wrap gap-2.5" role="group" aria-label="Зоны">
        {#each zones as z (z)}
          {@const on = list.includes(z)}
          <button type="button" aria-pressed={on} disabled={busy} onclick={() => (on ? remove(z) : add(z))}
                  class="flex min-h-13 min-w-22 cursor-pointer items-center justify-center gap-1.5 rounded-xl border-2 px-3 font-display text-2xl {on ? 'border-tile-sun bg-tile-sun' : 'border-dashed border-input text-muted-foreground'}">
            {#if on}<Check class="size-4.5" />{:else}<Plus class="size-4.5" />{/if}{displayDomain(z)}
          </button>
        {/each}
      </div>
      <p class="text-sm text-muted-foreground">Нажмите, чтобы включить или выключить все сайты с таким окончанием.</p>
    {:else}
      <p class="text-muted-foreground">Впишите выше окончание адреса, например .org, и все такие сайты пойдут напрямую.</p>
    {/if}
  </section>

  <h3 class="mt-2 px-1 font-display text-xl">Отдельные сайты</h3>
  {#if sites.length}
    <ul data-slot="sites" class="divide-y divide-border overflow-hidden rounded-3xl bg-card shadow-card">
      {#each sites as d (d)}
        <li class="flex min-h-14 items-center gap-2 py-1 pr-2 pl-5">
          <span class="min-w-0 flex-1 wrap-anywhere">{displayDomain(d)}</span>
          <Button variant="ghost" size="icon" class="text-muted-foreground" aria-label="Убрать {displayDomain(d)}" disabled={busy} onclick={() => remove(d)}><X /></Button>
        </li>
      {/each}
    </ul>
    <p class="px-1 text-sm text-muted-foreground">Адрес действует вместе с поддоменами: example.com включает и mail.example.com.</p>
  {:else}
    <div data-slot="sites" class="flex items-center gap-3 rounded-3xl bg-card p-5 shadow-card"><Sticker kind="orange" /><p>Отдельных сайтов пока нет. Добавьте первый выше.</p></div>
  {/if}

  <section class="flex flex-col gap-3 rounded-3xl bg-card p-5 pb-6 shadow-card">
    <h3 class="font-display text-xl">Готовый список</h3>
    <p class="text-muted-foreground">{imported > 0 ? `Популярные сайты добавлены к вашим, адресов: ${imported}.` : 'Популярные сайты добавятся к вашим одной кнопкой.'}</p>
    <Button variant="outline" disabled={busy} onclick={updateReadyList}>Обновить готовый список</Button>
  </section>

  <details class="rounded-3xl bg-card px-5 py-2 shadow-card">
    <summary class="min-h-12 cursor-pointer font-semibold">Править списком</summary>
    <div class="flex flex-col gap-3 pb-4">
      <Field label="Ваш список" hint="Каждый адрес своей строкой. Зона пишется с точкой: .org">
        <Textarea bind:value={bulk} rows="6" disabled={busy} />
      </Field>
      <Button variant="outline" disabled={busy} onclick={saveBulk}>Сохранить список</Button>
    </div>
  </details>
{/if}
