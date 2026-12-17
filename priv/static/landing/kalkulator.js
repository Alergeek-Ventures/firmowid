// project profitability calculator: the page holds the result of the example, this keeps it current
(function () {
  var form = document.getElementById('kr-form');
  if (!form) return;
  var NBSP = '\u00a0';
  var $ = function (id) { return document.getElementById(id); };

  // accepts "24 000", "24.000", "1500,50" and "1500.50"; an empty field counts as 0
  function read(input) {
    var text = input.value.replace(/\s/g, '');
    if (text.indexOf(',') >= 0 || /^\d{1,3}(\.\d{3})+$/.test(text)) text = text.replace(/\./g, '');
    text = text.replace(',', '.');
    var valid = /^(\d+\.?\d*|\.\d+)?$/.test(text) && !(input.id === 'kr-target' && +text >= 100);
    input.setAttribute('aria-invalid', !valid);
    return valid ? +text : NaN;
  }

  function number(value, digits) {
    var parts = Math.abs(value).toFixed(digits).split('.');
    // Polish groups thousands from five digits up
    if (parts[0].length > 4) parts[0] = parts[0].replace(/\B(?=(\d{3})+$)/g, NBSP);
    var text = parts.join(',');
    return (value < 0 && /[1-9]/.test(text) ? '\u2212' : '') + text;
  }
  var zl = function (value, digits) { return number(value, digits || 0) + NBSP + 'zł'; };

  function show(values) {
    Object.keys(values).forEach(function (id) { $(id).textContent = values[id]; });
  }

  function calculate() {
    var income = read($('kr-income')), hours = read($('kr-hours')), rate = read($('kr-rate'));
    var direct = read($('kr-direct')), overhead = read($('kr-overhead')), target = read($('kr-target'));

    if ([income, hours, rate, direct, overhead, target].some(isNaN)) {
      show({
        'kr-margin': '–', 'kr-profit': '–', 'kr-cost': '–', 'kr-hourly': '–', 'kr-limit': '–', 'kr-price': '–',
        'kr-say': isNaN(target) ? 'Docelowa rentowność musi być liczbą od 0 do 99,9.' : 'Popraw zaznaczone pole: wpisz liczbę, na przykład 1500,50.'
      });
      return;
    }

    var cost = hours * rate + direct + overhead;
    var profit = income - cost;
    var limit = rate > 0 ? Math.floor((income - direct - overhead) / rate + 1e-9) : null;
    var say;
    if (!income) say = 'Wpisz przychód, żeby zobaczyć rentowność.';
    else if (profit < 0) say = 'Dopłacasz do tego projektu ' + zl(-profit) + '.';
    else say = 'Z' + NBSP + 'każdych 100' + NBSP + 'zł przychodu zostaje ' + zl(profit / income * 100, 2) + '.';

    show({
      'kr-margin': income ? number(profit / income * 100, 1) + '%' : '–',
      'kr-profit': zl(profit),
      'kr-cost': zl(cost),
      'kr-hourly': hours ? zl(profit / hours, 2) : '–',
      'kr-limit': limit === null ? '–' : limit < 0 ? 'strata od początku' : number(limit, 0) + NBSP + 'h',
      'kr-goal': String(target).replace('.', ',') + '%',
      'kr-price': zl(Math.ceil(cost / (1 - target / 100) - 1e-9)),
      'kr-say': say
    });
  }

  form.addEventListener('input', calculate);
  form.addEventListener('submit', function (e) { e.preventDefault(); });
  // the browser may restore earlier answers when the visitor comes back to the page
  addEventListener('pageshow', calculate);
})();
