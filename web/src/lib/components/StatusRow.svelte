<script>
  import * as Item from '$lib/components/ui/item/index.js';
  let { tone = 'default', value = '', label, children } = $props();
  const TONE = { ok: 'text-success', bad: 'text-destructive', default: '' };
</script>

<Item.Root size="sm">
  <Item.Content>
    <Item.Description>{#if label}{label}{/if}{@render children?.()}</Item.Description>
    <Item.Title class="max-w-full text-base font-semibold wrap-anywhere {TONE[tone]}">{value}</Item.Title>
  </Item.Content>
</Item.Root>
