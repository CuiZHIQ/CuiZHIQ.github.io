// Keep the native disclosure lists usable without JavaScript.
const filters = document.querySelector('.publication-filters');
const groups = [...document.querySelectorAll('.publication-section')];

function showGroup(selected) {
  groups.forEach((group, i) => {
    const active = group === selected;
    group.hidden = !active;
    group.open = active;
    filters.children[i].setAttribute('aria-pressed', String(active));
  });
}

for (const group of groups) {
  const button = document.createElement('button');
  button.type = 'button';
  button.setAttribute('aria-controls', group.id);
  button.textContent = group.dataset.label;
  const count = document.createElement('small');
  count.textContent = group.querySelectorAll('.paper-box').length;
  button.append(' ', count);
  button.addEventListener('click', () => showGroup(group));
  filters.append(button);
  group.querySelector('summary').hidden = true;
}
showGroup(groups.find(group => group.open) || groups[0]);
filters.hidden = false;

function resource(label, url) {
  const link = document.createElement('a');
  link.href = url;
  link.textContent = label;
  return link;
}

for (const card of document.querySelectorAll('.paper-box')) {
  const text = card.querySelector('.paper-box-text');
  const title = text.querySelector('p > a');
  if (!title) continue;

  const venue = text.querySelector('p:nth-child(3)');
  if (venue && [card.querySelector('.badge').textContent, 'arXiv preprint'].includes(venue.textContent.trim())) {
    venue.hidden = true;
  }

  const actions = document.createElement('div');
  actions.className = 'paper-actions';
  if (title.href.startsWith('https://arxiv.org/abs/')) {
    actions.append(resource('arXiv', title.href), resource('PDF', title.href.replace('/abs/', '/pdf/')));
  } else {
    actions.append(resource('Paper', title.href));
  }
  if (card.dataset.code) actions.append(resource('Code', card.dataset.code));
  text.append(actions);
}
