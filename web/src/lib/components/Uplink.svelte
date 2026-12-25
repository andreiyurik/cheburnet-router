<script>
  import { onDestroy } from 'svelte';
  import logo from '../../assets/cheburashka.png';
  import { cheburnet, isAccessDenied } from '../ubus.js';
  import { BAND_NAMES, uplinkView } from '../panel.js';
  import { signalWord, usableBands, bestBand, bandAdvice, joinFailure, lanMove, whenReachable } from '../uplink.js';
  import * as Card from '$lib/components/ui/card/index.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Input from '$lib/components/ui/input/input.svelte';
  import RadioCard from '$lib/components/ui/radio-card/radio-card.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import Field from '$lib/components/Field.svelte';
  import LanAddress from '$lib/components/LanAddress.svelte';

  let { uplink, token = '', wizard = false, onDenied = () => {}, onChanged = () => {} } = $props();

  let nets = $state(null);
  let picked = $state(null);
  let band = $state('');
  let key = $state('');
  let phase = $state('');
  let note = $state('');
  let newIp = $state('');
  let movedTo = $state('');
  let gone = false;
  let stopWaiting = () => {};
  onDestroy(() => {
    gone = true;
    stopWaiting();
  });
  const target = $derived(lanMove(movedTo, logo, location.href, wizard ? token.trim() : ''));

  const now = $derived(uplinkView(uplink));
  const open = $derived(picked?.bands[band]?.security === 'none');
  const ready = $derived(open || key.length >= 8);
  const call = (name, args = {}) =>
    wizard ? cheburnet(`setup_${name}`, { ...args, token: token.trim() }) : cheburnet(`uplink_${name}`, args);

  async function guard(what, fn, again) {
    phase = what;
    note = '';
    try {
      await fn();
    } catch (e) {
      if (isAccessDenied(e)) onDenied(again);
      else note = e.message;
    } finally {
      phase = '';
    }
  }

  const scan = () => guard('scan', async () => {
    picked = null;
    nets = null;
    await call('scan');
    const p = await finished();
    if (p.result !== 'ok') throw new Error('Роутер не смог найти сети. Попробуйте ещё раз через минуту.');
    nets = JSON.parse(p.log).networks;
  }, scan);

  function pick(net) {
    picked = net;
    band = bestBand(net);
    key = '';
    note = '';
    newIp = '';
  }

  async function finished() {
    for (let silent = 0; !gone && silent < 45;) {
      await new Promise((done) => setTimeout(done, 2000));
      try {
        const p = await cheburnet('install_progress');
        silent = 0;
        if (p.done) return p;
      } catch {
        silent++;
      }
    }
    throw new Error(movedTo ? `Подключитесь к сети роутера заново и откройте новый адрес: ${movedTo}.` : 'Связь с роутером пропала. Подключитесь к его сети заново и обновите страницу.');
  }

  const join = (lan_ip) => guard('join', async () => {
    const name = picked.ssid;
    const args = { ssid: name, band, security: picked.bands[band].security };
    if (!open) args.key = key;
    if (lan_ip) args.lan_ip = lan_ip;
    await call('join', args);
    if (lan_ip) {
      movedTo = lan_ip;
      stopWaiting = whenReachable(target, () => {});
    }
    const p = await finished();
    if (p.result !== 'ok') stopWaiting();
    if (p.result !== 'ok') {
      const why = joinFailure(p.reason);
      movedTo = '';
      newIp = why.ip;
      note = why.text;
      return;
    }
    picked = nets = null;
    key = newIp = '';
    note = p.reason === 'no_internet'
      ? `Подключились к «${name}», но интернета там, похоже, нет. Если сеть просит войти через свою страницу, ${wizard ? '' : 'на главной включите «Интернет без VPN», затем '}откройте любой сайт и войдите.`
      : `Готово: роутер подключён к «${name}».`;
    await onChanged();
  }, () => join(lan_ip));

  const leave = () => guard('leave', async () => {
    await call('leave');
    const p = await finished();
    note = p.result === 'ok' ? 'Сеть забыта, её пароль стёрт.' : 'Отключить не получилось. Попробуйте ещё раз.';
    await onChanged();
  }, leave);
</script>

<div data-slot="uplink" class="flex flex-col gap-3.5">
  <Card.Root>
    <h3 class="font-display text-xl">{uplink?.active ? `Сейчас: ${now.value}` : 'Интернета пока нет'}</h3>
    <p>{uplink?.active ? `Интернет приходит ${uplink.active === 'cable' ? 'по кабелю' : uplink.active === 'usb' ? 'от телефона по USB' : now.hint}.` : 'Подойдёт любой способ: кабель, чужой Wi-Fi или телефон.'}</p>
    {#if uplink?.wifi && !wizard}
      {#if uplink.active !== 'wifi'}<p class="text-sm text-muted-foreground">Wi-Fi «{uplink.wifi.ssid}» {uplink.active ? 'в запасе: включится, если основной канал пропадёт' : 'сейчас не отвечает'}.</p>{/if}
      {#if uplink.wifi.band === '2g'}<p class="text-sm text-muted-foreground">Подключено на 2,4 ГГц. На 5 ГГц быстрее и стабильнее.</p>{/if}
      <Button variant="outline" disabled={!!phase} onclick={leave}>{#if phase === 'leave'}<Spinner />Отключаю…{:else}Забыть «{uplink.wifi.ssid}»{/if}</Button>
    {/if}
  </Card.Root>

  <Card.Root>
    <h3 class="font-display text-xl">По Wi-Fi</h3>
    {#if !uplink?.can_wifi}
      <p>Этот роутер так не умеет: у него один радиомодуль, и он занят вашей сетью.</p>
    {:else}
      <p>Роутер подключится к другому Wi-Fi, как телефон, и раздаст его вашим устройствам.</p>
      <Button size="lg" variant={nets ? 'outline' : 'default'} disabled={!!phase} onclick={scan}>
        {#if phase === 'scan'}<Spinner />Ищу, это до минуты…{:else}{nets ? 'Искать ещё раз' : 'Найти сети'}{/if}
      </Button>
      {#if nets?.length === 0}<p>Сетей не видно. Поставьте роутер ближе к той сети.</p>{/if}
      {#if nets?.length && !picked}
        <ul class="flex flex-col gap-2">
          {#each nets as net (net.ssid)}
            {@const bands = usableBands(net)}
            <li>
              <Button variant="outline" class="w-full flex-col items-start! gap-0 text-left" disabled={!!phase || !bands.length} onclick={() => pick(net)}>
                <span class="font-semibold wrap-anywhere">{net.ssid}</span>
                <span class="text-sm font-normal">
                  {#if bands.length}{bands.map((b) => BAND_NAMES[b]).join(' и ')}, {signalWord(net.bands[bestBand(net)].signal)}{:else}такая защита не поддерживается{/if}
                </span>
              </Button>
            </li>
          {/each}
        </ul>
      {/if}
    {/if}
  </Card.Root>

  {#if picked}
    <Card.Root>
      <h3 class="font-display text-xl wrap-anywhere">{picked.ssid}</h3>
      {#if usableBands(picked).length > 1}
        <div role="radiogroup" aria-label="Частота" class="flex flex-col gap-2">
          {#each usableBands(picked) as b (b)}
            <RadioCard inset bind:group={band} value={b} disabled={!!phase}>
              <span class="block font-semibold">{BAND_NAMES[b]}{b === '2g' ? '' : ' — лучше'}</span>
              <span class="text-sm">{signalWord(picked.bands[b].signal)}</span>
            </RadioCard>
          {/each}
        </div>
      {/if}
      {#if bandAdvice(picked, band)}<p data-slot="band-advice" class="rounded-2xl bg-tile-sun px-4 py-3 text-foreground">{bandAdvice(picked, band)}</p>{/if}
      {#if open}
        <p>Сеть без пароля.</p>
      {:else}
        <Field label="Пароль этой сети">
          <Input type="password" bind:value={key} autocomplete="off" disabled={!!phase} />
        </Field>
      {/if}
      <p class="text-sm text-muted-foreground">Ваш Wi-Fi на {BAND_NAMES[band]} выключится: эта антенна займётся приёмом. На остальных частотах он продолжит работать.</p>
      {#if newIp}
        <p>Новый адрес: <strong>{newIp}</strong>. Панель будет открываться по нему, запишите.</p>
      {/if}
      <div class="flex flex-wrap gap-3">
        <Button variant="outline" class="flex-1" disabled={!!phase} onclick={() => (picked = null)}>Назад к списку</Button>
        <Button class="flex-1" disabled={!!phase || !ready} onclick={() => join(newIp)}>
          {#if phase === 'join'}<Spinner />Подключаюсь…{:else}{newIp ? 'Сменить адрес и подключить' : 'Подключить'}{/if}
        </Button>
      </div>
      {#if phase === 'join'}<p class="text-sm text-muted-foreground">До минуты. Если ваш Wi-Fi пропадёт, подождите и подключитесь к нему снова.</p>{/if}
    </Card.Root>
  {/if}

  {#if movedTo}
    <p>Роутер переезжает: страница откроется сама, обычно это до минуты. Если нет, откройте <a href={target.page}>http://{movedTo}/cheburnet/</a></p>
  {/if}
  {#if note}<p role="status" class="rounded-2xl bg-primary px-4 py-3 text-primary-foreground">{note}</p>{/if}

  <Card.Root>
    <h3 class="font-display text-xl">От телефона</h3>
    <p>Соедините телефон с USB-портом роутера и включите на нём раздачу: «Режим модема» на iPhone или «USB-модем» на Android. Дальше роутер сам.</p>
    <p class="text-sm text-muted-foreground">iPhone спросит, доверять ли устройству: разрешите. Порядок такой: кабель, потом телефон, потом Wi-Fi. Если один канал пропал, роутер перейдёт на следующий.</p>
  </Card.Root>

  <LanAddress {token} {wizard} {onDenied} />
</div>
