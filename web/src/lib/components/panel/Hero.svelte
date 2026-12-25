<script>
  import pet from '../../../assets/cheburashka-panel.png';
  import Wrench from '@lucide/svelte/icons/wrench';
  import ShieldOff from '@lucide/svelte/icons/shield-off';
  import Scene from './Scene.svelte';
  import { JOKES } from '$lib/panel.js';
  let { kind, travel, view, children } = $props();
  let joke = $state(Math.floor(Math.random() * JOKES.length));
  const TONE = {
    up: 'bg-hero-ok text-hero-foreground', dns: 'bg-hero-bad text-hero-foreground',
    down: 'bg-hero-bad text-hero-foreground', offline: 'bg-hero-bad text-hero-foreground', fixing: 'bg-hero-bad text-hero-foreground',
    paused: 'bg-tile-sun text-foreground',
  };
</script>

<section data-slot="hero" class="relative overflow-hidden rounded-3xl px-5 pt-[226px] pb-6 shadow-card {TONE[kind]}">
  <Scene {kind} {travel} />
  <p data-slot="say" class="absolute top-3.5 left-3.5 w-[calc(100%-190px)] max-w-56 rounded-2xl border-2 border-[#3b2219] bg-white px-3 py-2 text-[0.9rem] leading-tight font-semibold text-black max-[350px]:text-[0.8rem]">
    {view.say || JOKES[joke]}
  </p>
  <button type="button" aria-label="Чебурашка" class="absolute top-6 right-0 size-42 cursor-pointer transition-transform active:-translate-y-1.5 motion-reduce:transition-none"
          onclick={() => (joke = (joke + 1) % JOKES.length)}>
    <img src={pet} alt="" class="size-full" width="168" height="168" />
    {#if kind !== 'up'}
      <span data-slot="sign" class="absolute top-[16.6%] left-[48%] grid h-[22.4%] w-[28%] place-items-center bg-white text-black">
        {#if kind === 'paused'}<ShieldOff class="size-6" />{:else}<Wrench class="size-6" />{/if}
      </span>
    {/if}
  </button>
  <div class="relative flex flex-col gap-2" aria-live="polite">
    <h3 class="font-display text-3xl leading-tight">{view.title}</h3>
    {#if view.text}<p>{view.text}</p>{/if}
    {@render children?.()}
  </div>
</section>
