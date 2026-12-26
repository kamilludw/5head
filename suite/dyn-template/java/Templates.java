import java.util.List;

final class Templates {
    static final List<String> SOURCES = List.of(
            """
            <!doctype html>
            <html lang="en">
            <head><title>{{brand}} | {{screen.city}}</title><style>body{margin:0;font:700 4vh/1.2 sans-serif}.alert{background:#c00;color:#fff}</style></head>
            <body class="weather {{weather.kind}}{{#if screen.portrait}} portrait{{/if}}" data-screen="{{screen.code}}">
            <h1>{{screen.city | upper}}: {{weather.high}}&deg;</h1>
            {{#if weather.alert}}<p class="alert">{{weather.alert}}</p>{{else}}<p>No warnings until {{now | date:time}}</p>{{/if}}
            <ol>
            {{#each weather.days}}  <li class="{{kind}}"><time datetime="{{at | date:iso}}">{{at | date:day}}</time> <b>{{high}}</b> / {{low}}{{#if rain}} <i>{{rain}} mm</i>{{/if}}</li>
            {{/each}}</ol>
            <footer>{{brand}} &middot; {{screen.name}}</footer>
            </body>
            </html>
            """,
            """
            <!doctype html>
            <html lang="en">
            <head><title>Departures</title><style>table{width:100%;border-collapse:collapse}td{padding:1vh 1vw}.late{color:#fa0}</style></head>
            <body class="departures" data-screen="{{screen.code}}">
            <header>{{screen.name | upper}} <time>{{now | date:time}}</time></header>
            <table>
            {{#each departures}}<tr{{#if delay}} class="late"{{/if}}>
              <td>{{at | date:time}}</td><td>{{line}}</td><td>{{to}}<small>{{#each via}} &rarr; {{this}}{{/each}}</small></td>
              <td>{{platform | pad:2}}</td><td>{{#if delay}}+{{delay}} min{{else}}On time{{/if}}</td>
            </tr>
            {{/each}}</table>
            <footer>Sponsored by {{brand}}</footer>
            </body>
            </html>
            """,
            """
            <!doctype html>
            <html lang="en">
            <head><title>{{brand}}: menu</title><style>.hot::after{content:"*"}dl{display:grid;grid-template-columns:1fr auto}</style></head>
            <body class="menu" data-screen="{{screen.code}}" style="width:{{screen.width}}px;height:{{screen.height}}px">
            <h1>{{brand}}</h1>
            {{#each menu}}<section>
              <h2>{{title | upper}}</h2>
              <dl>
            {{#each dishes}}    <dt{{#if hot}} class="hot"{{/if}}>{{name}}{{#each labels}} <span>{{this}}</span>{{/each}}</dt><dd>{{price | money:EUR}}</dd>
            {{/each}}  </dl>
            </section>
            {{/each}}<footer>{{screen.name}}, {{screen.city}}</footer>
            </body>
            </html>
            """,
            """
            <!doctype html>
            <html lang="en">
            <head><title>Offers near {{screen.name}}</title><style>del{opacity:.6}article{float:left;width:33%}.low{color:red}</style></head>
            <body class="offers {{screen.venue}}" data-screen="{{screen.code}}">
            {{#each offers}}<article id="offer-{{sku | pad:8}}">
              <h2>{{name}}</h2>
              <p>{{price | money:GBP}}{{#if was}} <del>{{was | money:GBP}}</del>{{/if}}</p>
              {{#if left}}<p class="low">Only {{left}} left at {{brand}}</p>{{else}}<p>In stock</p>{{/if}}
              <small>Ends {{ends | date:day}}, {{ends | date:time}}</small>
            </article>
            {{/each}}<footer>{{#each screen.tags}}#{{this}} {{/each}}</footer>
            </body>
            </html>
            """,
            """
            <!doctype html>
            <html lang="en">
            <head><title>Fixtures</title><style>.live{animation:pulse 1s infinite}td{text-align:center}</style></head>
            <body class="fixtures" data-screen="{{screen.code}}">
            <h1>{{now | date:day | upper}}</h1>
            <table>
            {{#each fixtures}}<tr{{#if live}} class="live"{{/if}}><td>{{home}}</td><td>{{#if live}}{{goals}}&ndash;{{against}} <b>{{minute}}'</b>{{else}}{{at | date:time}}{{/if}}</td><td>{{away}}</td><td>{{stake | money:SEK}}</td></tr>
            {{/each}}</table>
            <footer>Watch at {{brand}}, {{screen.city}}</footer>
            </body>
            </html>
            """);

    private Templates() {}
}
