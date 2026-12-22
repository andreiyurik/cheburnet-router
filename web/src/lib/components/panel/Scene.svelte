<script>
  let { kind, travel = false } = $props();
  const LABEL = {
    up: 'Поезд едет через туннель', dns: 'Поезд едет через туннель', down: 'Туннель завален, поезд стоит',
    fixing: 'Туннель расчищают', paused: 'Туннель закрыт, машины едут мимо',
  };
  const running = $derived(kind === 'up' || kind === 'dns');
  const blocked = $derived(kind === 'down' || kind === 'fixing');
  const palette = $derived(blocked
    ? '[--sky:#ffc9a8] [--hill:#c98f63] [--far:#e8ae84] dark:[--sky:#47243a] dark:[--hill:#7a4640] dark:[--far:#5f3440]'
    : kind === 'paused'
      ? '[--sky:#fff0c2] [--hill:#b9c07a] [--far:#d9d79c] dark:[--sky:#3d3548] dark:[--hill:#66683f] dark:[--far:#4d4c45]'
      : '[--sky:#a8dcf3] [--hill:#7cc27a] [--far:#a5d9a0] dark:[--sky:#1c2c50] dark:[--hill:#2f6b52] dark:[--far:#264a55]');
</script>

{#snippet wheels(xs, y)}
  {#each xs as x}<circle cx={x} cy={y} r="5" fill="#4a4550" />{/each}
{/snippet}

{#snippet train()}
  <g transform="translate(0 146)">
    <path fill="#4a4550" d="M10 3h8v9h-8z" /><rect x="3" y="11" width="27" height="15" rx="5" fill="#e8533f" />
    <path fill="#e8533f" d="M26 3h17v23H26z" /><rect x="30" y="7" width="9" height="8" rx="2" fill="#ffe9a8" />
    <path d="M43 23h6" /><rect x="49" y="6" width="36" height="20" rx="4" fill="#ffd34d" />
    <path fill="#fff" d="M55 11h8v7h-8zM70 11h8v7h-8z" />{@render wheels([10, 22, 37, 57, 77], 28)}
  </g>
{/snippet}

{#snippet car(color)}
  <g transform="translate(0 176)">
    <path fill={color} d="M2 20v-7q0-3 4-3l5-1 6-8h16l7 9q6 0 6 5v5z" />
    <path fill="#e8f7ff" d="M17 9l4-5h4v5zM29 4h3l4 5h-7z" />{@render wheels([12, 36], 21)}
  </g>
{/snippet}

<svg viewBox="0 0 358 210" preserveAspectRatio="xMinYMax slice" role="img" aria-label={LABEL[kind]}
     class="absolute inset-x-0 top-0 h-[210px] w-full [--road:#d9c7ac] dark:[--road:#5b5269] {palette}"
     fill="none" stroke="#3b2219" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">
  <defs><clipPath id="tunnel"><path d="M72 0H700V210H72z" /></clipPath></defs>
  <rect width="700" height="210" fill="var(--sky)" stroke="none" />
  <g class="sm:translate-y-[48px]">
    <g class="hidden dark:block">
      <g fill="#fff" stroke="none">{#each [[196, 30], [214, 80], [340, 24], [330, 96], [182, 104]] as [x, y]}<circle cx={x} cy={y} r="1.6" />{/each}</g>
      <path fill="#ffe9a8" d="M207 48a15 15 0 1 0 14 21 13 13 0 0 1-14-21z" />
    </g>
    <circle class="dark:hidden" cx="206" cy="52" r="15" fill="#ffd34d" />
  </g>
  <path fill="var(--far)" stroke="none" d="M90 178q60-62 130-34 60-42 150 4 100-30 340 0v40H90z" />
  <path fill="var(--hill)" d="M-10 180V122Q20 84 66 92q52 6 66 50 6 22 26 38z" />
  <path fill="#b9aca4" d="M34 178v-28q0-34 37-34t37 34v28z" /><path fill="#2b2029" d="M43 178v-26q0-27 28-27t28 27v26z" />
  <path fill="var(--road)" d="M-10 178H700V220H-10z" /><path d="M0 195H700" stroke="#fff" stroke-dasharray="14 12" />
  {#if running}
    <g clip-path="url(#tunnel)"><g class="train">{@render train()}</g></g>
  {:else if blocked}
    <g class={kind === 'fixing' ? 'shake' : ''}>
      <path fill="#a3968f" d="M40 178l6-24 15-9 10 8 14-12 16 14 6 23z" /><path fill="#c3b7ae" d="M54 178l5-14 14-3 8 17z" />
    </g>
    <g transform="translate(116 0)">{@render train()}</g>
  {:else}
    <path fill="#e0a05c" d="M38 136l66 26-3 9-66-26zM104 136l-66 26 3 9 66-26z" />
  {/if}
  {#if kind === 'paused' || !travel}<g class="car"><g transform="translate(118 0)">{@render car('#4aa3df')}</g></g>{/if}
  {#if kind === 'paused'}<g class="car late"><g transform="translate(20 0)">{@render car('#e8533f')}</g></g>{/if}
</svg>

<style>
  .train { animation: go 7s linear infinite; }
  .car { animation: drive 5.5s linear 1s infinite backwards; }
  .late { animation-duration: 7.5s; animation-delay: 3.4s; }
  .shake { animation: shake 0.35s linear infinite; }
  @keyframes go { from { transform: translateX(400px); } 80%, to { transform: translateX(-40px); } }
  @keyframes drive { from { transform: translateX(460px); } to { transform: translateX(-90px); } }
  @keyframes shake { 25% { transform: translate(-2px, 1px); } 75% { transform: translate(2px, -1px); } }
  @media (prefers-reduced-motion: reduce) {
    .train, .car, .shake { animation: none; }
    .train { transform: translateX(118px); }
    .late { transform: translateX(90px); }
  }
</style>
