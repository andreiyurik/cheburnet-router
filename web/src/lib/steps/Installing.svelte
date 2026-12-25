<script>
  import { onDestroy } from 'svelte';
  import mascot from '../../assets/cheburashka.png';
  import { cheburnet } from '../ubus.js';
  import { STEP_LABELS, installPlan, explainFail, SUPPORT } from '../logic.js';
  import * as Card from '$lib/components/ui/card/index.js';
  import * as Alert from '$lib/components/ui/alert/index.js';
  import Button from '$lib/components/ui/button/button.svelte';
  import Spinner from '$lib/components/ui/spinner/spinner.svelte';
  import CheckList from '$lib/components/CheckList.svelte';
  import StatusIcon from '$lib/components/StatusIcon.svelte';
  import LogView from '$lib/components/LogView.svelte';

  // args — { awg_conf, root_password, [ssid, wifi_key], domains, token } для метода install.
  // onDone — установка завершилась успешно. onRetry — вернуться на Setup при ошибке.
  // resume — установка уже идёт на роутере (страницу перезагрузили): только поллинг, без install.
  let { args, resume = false, onDone, onRetry } = $props();

  let phase = $state('starting'); // starting | running | ok | fail
  let step = $state('');
  let log = $state('');
  let logEl = $state(null); // <pre> живого лога — прокручиваем к свежим строкам

  // При обновлении лога держим прокрутку внизу (свежие строки видны без ручного скролла).
  $effect(() => {
    log; // зависимость
    if (logEl) logEl.scrollTop = logEl.scrollHeight;
  });

  const stepLabel = $derived(STEP_LABELS[step] ?? step ?? '…');
  // Чеклист шагов: видно, сколько пройдено и сколько осталось, — одна меняющаяся строка на
  // 1–3 минуты без интернета читалась как «зависло».
  const plan = installPlan(args);
  const planIdx = $derived(plan.findIndex((p) => p.id === step));
  const planItems = $derived(
    plan.map((p, i) => ({ mark: i < planIdx ? 'ok' : i === planIdx ? 'running' : 'pending', text: p.label }))
  );
  // Подряд неудачные опросы прогресса = страница потеряла роутер (обычно включился новый Wi-Fi
  // и устройство ушло из сети роутера). Это штатно — объясняем, как вернуться, и продолжаем поллить.
  let pollFails = $state(0);
  const lostContact = $derived(pollFails >= 4);
  let error = $state('');
  let advice = $state(null); // { title, items[] } — адресная диагностика по reason
  let timer = null;

  // Адресная диагностика — чистая explainFail (logic.js, под vitest). error=null у
  // генерик-ветки → оставляем текст, выставленный вызывающим («не удалась» / «аварийно»).
  function applyFail(reason) {
    const ex = explainFail(reason, args?.protocol);
    if (ex.error) error = ex.error;
    advice = ex.advice;
  }

  // Движок ставит долго (apk + шаги) — install лишь запускает фон и возвращает {started};
  // прогресс тянем поллингом install_progress (см. engine/ubus: фон+poll).
  async function start() {
    try {
      if (!resume) await cheburnet('install', args);
      phase = 'running';
      poll();
      timer = setInterval(poll, 2000);
    } catch (e) {
      error = e.message;
      phase = 'fail';
    }
  }

  async function poll() {
    try {
      const p = await cheburnet('install_progress');
      pollFails = 0;
      step = p.step ?? '';
      log = p.log ?? '';
      if (p.done) {
        stop();
        if (p.result === 'ok') {
          // Экран успеха НЕ убегает в панель сам: это момент прочитать «готово», благодарность
          // и контакт — дальше человек уходит кнопкой.
          phase = 'ok';
        } else if (p.result === 'cancelled') {
          phase = 'fail';
          error = 'Установка отменена — изменения откатаны.';
          advice = null;
        } else if (p.result === 'crashed') {
          phase = 'fail';
          error = 'Установщик аварийно завершился.';
          applyFail(null);
        } else {
          phase = 'fail';
          error = 'Установка не удалась.';
          applyFail(p.reason ?? null);
        }
      }
    } catch {
      // сбой поллинга не валим — следующий тик повторит; после нескольких подряд
      // покажется подсказка «страница потеряла роутер» (lostContact)
      pollFails += 1;
    }
  }

  function stop() {
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
  }

  // Отмена: kill фоновой установки + откат снимка (движок). Токен — тот же, что у install.
  async function cancel() {
    if (!confirm('Прервать установку? Уже применённые шаги будут откатаны.')) return;
    cancelling = true;
    try {
      await cheburnet('install_cancel', { token: args.token });
      // дальнейшее покажет обычный поллинг (done + result=cancelled)
    } catch (e) {
      step = `(не удалось отменить: ${e.message})`;
      cancelling = false;
    }
  }

  let cancelling = $state(false);
  let copied = $state(false);
  let logExpanded = $state(false); // живая консоль: полоска 180px ↔ полная высота
  // Кнопка разворачивания появляется, только когда лог реально не влезает в полоску
  // (~9 строк на 180px) — на коротком логе она обещала бы то, чего нет.
  const logOverflows = $derived(log.split('\n').length > 9);

  // Копировать журнал: главное, что нужно приложить к вопросу о сбое.
  // ВАЖНО: navigator.clipboard работает только на https, а мастер живёт на http://192.168.1.1 —
  // поэтому основной путь здесь fallback через скрытый textarea + execCommand (работает на http).
  async function copyLog() {
    let done = false;
    try {
      await navigator.clipboard.writeText(log);
      done = true;
    } catch {
      const ta = document.createElement('textarea');
      ta.value = log;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      try { done = document.execCommand('copy'); } catch { /* совсем без клипборда — есть «Скачать» */ }
      ta.remove();
    }
    if (done) {
      copied = true;
      setTimeout(() => (copied = false), 2000);
    }
  }

  // Скачать журнал файлом — надёжный путь передать лог (Blob-download работает и на http).
  function downloadLog() {
    const blob = new Blob([log], { type: 'text/plain' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'cheburnet-журнал.txt';
    a.click();
    URL.revokeObjectURL(a.href);
  }

  onDestroy(stop);
  start();
  import * as Empty from '$lib/components/ui/empty/index.js';
  import * as Item from '$lib/components/ui/item/index.js';
</script>

<Card.Root>
  <Card.Header>
    <Card.Title>Установка</Card.Title>
  </Card.Header>

  <Card.Content>
    {#if phase === 'starting'}
      <p class="text-muted-foreground">Запускаю…</p>
    {:else if phase === 'running'}
      {#if planIdx >= 0}
        <CheckList items={planItems} />
      {:else}
        <p class="flex items-center gap-2"><Spinner /> <strong>{stepLabel}</strong></p>
      {/if}
      {#if lostContact}
        <Alert.Root variant="warning">
          <StatusIcon tone="warn" />
          <Alert.Body>
          <Alert.Title>Страница потеряла связь с роутером — это ожидаемо</Alert.Title>
          <Alert.Description>
            Так бывает, когда включается новая сеть. Установка продолжается на самом роутере.
            {#if args.ssid}Подключитесь к Wi-Fi «{args.ssid}» и вернитесь сюда — страница
            подхватит прогресс сама.{:else}Переподключитесь к сети роутера (кабель или Wi-Fi) —
            страница подхватит прогресс сама.{/if}
          </Alert.Description>
          </Alert.Body>
        </Alert.Root>
      {/if}
      <p class="text-muted-foreground">Интернет и Wi-Fi сейчас пропадут — это нормально.
        <strong class="text-foreground">Не выключайте роутер и не закрывайте страницу.</strong>
        {#if step === 'health-check'}
          Идёт самый долгий шаг — проверка связи через туннель, до полминуты. Если сервер не
          ответит, роутер сам всё вернёт назад.
        {/if}</p>
      {#if log}
        <LogView text={log} live expanded={logExpanded} bind:el={logEl} />
        {#if logOverflows || logExpanded}
          <p class="text-sm">
            <Button variant="link" onclick={() => (logExpanded = !logExpanded)}>
              {logExpanded ? 'Свернуть журнал' : 'Развернуть журнал'}
            </Button>
          </p>
        {/if}
      {/if}
      {#if args.token}
        <Button variant="outline" disabled={cancelling} onclick={cancel}>
          {cancelling ? 'Отменяю…' : 'Отменить установку'}
        </Button>
      {/if}
    {:else if phase === 'ok'}
      <!-- Экран успеха: маскот «выпрыгивает», сверху осыпаются войлочные конфетти цветами темы.
           Всё чистый CSS, одноразовое (forwards), при prefers-reduced-motion — статика. -->
      <Empty.Root class="relative overflow-hidden p-4">
        <div class="pointer-events-none absolute inset-0 motion-reduce:hidden" aria-hidden="true">
          {#each Array(10) as _, i}<i class="confetti" style="--i:{i}"></i>{/each}
        </div>
        <Empty.Header>
          <Empty.Media><img src={mascot} alt="" width="96" height="96" class="mascot-pop" /></Empty.Media>
          <Empty.Title class="font-display text-2xl text-success">Готово! Роутер настроен.</Empty.Title>
          <Empty.Description>Wi-Fi уже раздаёт интернет — подключайте устройства.</Empty.Description>
        </Empty.Header>
      </Empty.Root>
      <Item.Root variant="muted">
        <Item.Content>
          <Item.Title class="font-semibold">Всё получилось? Поддержите проект</Item.Title>
          <Item.Description>cheburnet бесплатный и делается одним человеком.</Item.Description>
        </Item.Content>
        <Item.Footer>
          <Button variant="outline" href={SUPPORT.donateUrl} target="_blank" rel="noreferrer">Поддержать донатом</Button>
          <Button variant="ghost" href={SUPPORT.page} target="_blank" rel="noreferrer">Звезда на GitHub</Button>
        </Item.Footer>
      </Item.Root>
      <Button size="lg" class="w-full" onclick={onDone}>Открыть панель управления</Button>
    {:else if phase === 'fail'}
      <Alert.Root variant="destructive">
        <StatusIcon tone="bad" />
        <Alert.Body><Alert.Title>{error}</Alert.Title></Alert.Body>
      </Alert.Root>
      {#if advice}
        <Alert.Root variant="warning">
          <StatusIcon tone="warn" />
          <Alert.Body>
          <Alert.Title>{advice.title}</Alert.Title>
          {#if advice.items.length > 0}
            <Alert.Description>
              <ol class="mt-1 list-decimal pl-5">
                {#each advice.items as item}<li>{item}</li>{/each}
              </ol>
            </Alert.Description>
          {/if}
          </Alert.Body>
        </Alert.Root>
      {/if}
      <div class="flex flex-wrap gap-3">
        <Button class="min-w-35 flex-1" onclick={onRetry}>{advice?.action ?? 'Изменить данные и повторить'}</Button>
        {#if log}
          <Button variant="outline" onclick={copyLog}>{copied ? '✓ Скопировано' : 'Копировать журнал'}</Button>
          <Button variant="outline" onclick={downloadLog}>Скачать журнал</Button>
        {/if}
      </div>
      <!-- Куда писать — именно здесь: это единственный экран, где человек уже упёрся и ещё не ушёл.
           Полной диагностики тут нет намеренно: она admin-метод, а пароль root на этом шаге ещё не
           применён — сессии нет. Журнал установки при этом уже содержит всё нужное. -->
      <p class="text-sm text-muted-foreground">Не получается разобраться — напишите мне в Telegram
        <a href={SUPPORT.telegramUrl} target="_blank" rel="noreferrer">{SUPPORT.telegram}</a> и
        приложите журнал (кнопка выше). Когда роутер настроится, в панели появится кнопка
        «Собрать диагностику» — она вырезает пароли и ключи автоматически.</p>
    {/if}

    {#if log && phase !== 'running'}
      <details open={phase === 'fail'}>
        <summary class="cursor-pointer text-muted-foreground">Журнал</summary>
        <LogView text={log} class="mt-2" />
      </details>
    {/if}
  </Card.Content>
</Card.Root>

<style>
  /* Конфетти и «выпрыгивание» маскота: анимации через @keyframes — в утилитах Tailwind их нет,
     а тащить плагин анимаций ради одного экрана успеха дороже пяти строк CSS. */
  .mascot-pop { animation: pop 0.6s cubic-bezier(0.34, 1.56, 0.64, 1); }
  @keyframes pop {
    from { transform: scale(0.3) rotate(-8deg); opacity: 0; }
    to   { transform: scale(1) rotate(0); opacity: 1; }
  }
  .confetti {
    position: absolute;
    top: -8px;
    left: calc(6% + var(--i) * 9%);
    width: 8px; height: 8px;
    border-radius: 50%;
    background: var(--primary);
    opacity: 0;
    animation: fall 1.5s ease-in calc(var(--i) * 0.08s) 1 forwards;
  }
  .confetti:nth-child(3n) { background: var(--warning); width: 6px; height: 6px; }
  .confetti:nth-child(4n) { background: var(--success); }
  .confetti:nth-child(5n) { background: var(--destructive); border-radius: 2px; }
  @keyframes fall {
    0%   { transform: translateY(0) rotate(0); opacity: 0; }
    12%  { opacity: 0.9; }
    100% { transform: translateY(190px) rotate(220deg); opacity: 0; }
  }
  @media (prefers-reduced-motion: reduce) {
    .mascot-pop { animation: none; }
  }
</style>
