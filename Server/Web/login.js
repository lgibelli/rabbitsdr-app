const why = document.getElementById('why')
if (location.search === '?wrong') why.textContent = 'That isn’t the password.'
if (location.search === '?wait') why.textContent = 'That was wrong several times. Try again in ten seconds.'
why.hidden = !why.textContent
