<script>
  let { href, tone, label, value, hint, icon } = $props();
  const TONE = { sky: 'bg-tile-sky', sun: 'bg-tile-sun', rose: 'bg-tile-rose' };
</script>

<a {href} class="flex min-h-36 min-w-0 flex-col justify-between gap-2 rounded-3xl p-4 pb-5 text-foreground no-underline shadow-card transition-transform active:scale-[0.98] motion-reduce:transition-none {TONE[tone]}">
  <span class="flex min-h-13 items-center justify-between gap-1 text-[0.95rem]">{label} {@render icon?.()}</span>
  <span>
    <span class="block font-display leading-tight wrap-anywhere {value.length > 8 ? 'text-lg' : 'text-2xl'}">{value}</span>
    <span class="mt-0.5 block text-sm">{hint}</span>
  </span>
</a>
