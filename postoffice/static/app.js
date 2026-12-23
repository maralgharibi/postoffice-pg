// Small progressive enhancements (the pages work without JavaScript). No inline scripts: strict CSP.
document.addEventListener('DOMContentLoaded', () => {
  // Confirmation before destructive forms.
  document.querySelectorAll('form[data-confirm]').forEach((form) => {
    form.addEventListener('submit', (e) => {
      if (!window.confirm(form.dataset.confirm)) e.preventDefault();
    });
  });

  // Close flash messages.
  document.querySelectorAll('.flash-x').forEach((b) => b.addEventListener('click', () => b.parentElement.remove()));

  // Operations: filter cards by text and by group chip.
  const search = document.getElementById('opsearch');
  const chips = document.getElementById('opchips');
  if (search && chips) {
    let group = (chips.querySelector('.chip.on') || {}).dataset?.group || '';
    const norm = (s) => s.toLowerCase().replace(/ي/g, 'ی').replace(/ك/g, 'ک').replace(/‌/g, ' ');
    const apply = () => {
      const q = norm(search.value.trim());
      document.querySelectorAll('.opgroup').forEach((sec) => {
        let shown = 0;
        sec.querySelectorAll('.tile').forEach((t) => {
          const ok = (!group || sec.dataset.group === group) && (!q || norm(t.dataset.text).includes(q));
          t.classList.toggle('hidden', !ok);
          if (ok) shown += 1;
        });
        sec.classList.toggle('hidden', shown === 0);
      });
    };
    chips.addEventListener('click', (e) => {
      const chip = e.target.closest('.chip');
      if (!chip) return;
      chips.querySelectorAll('.chip').forEach((c) => c.classList.toggle('on', c === chip));
      group = chip.dataset.group;
      apply();
    });
    search.addEventListener('input', apply);
    apply();
  }

  // Number inputs: show thousands separators while typing; the server removes them.
  document.querySelectorAll('input.num').forEach((input) => {
    input.addEventListener('blur', () => {
      const raw = input.value.replace(/[,٬\s]/g, '').replace(/[۰-۹]/g, (d) => '۰۱۲۳۴۵۶۷۸۹'.indexOf(d));
      if (/^\d{4,}$/.test(raw)) input.value = Number(raw).toLocaleString('en-US');
    });
  });
});
