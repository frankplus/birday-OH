// Screen "Favorites": The statistics card (a summary of the events), the quick-glance row of the next ten days with the days that have an event marked, and the favorite events, each with its next date, its age and a countdown of the days left. Before there is a favorite: 'No favorites! Press the star to save an event in your favorites!'.
// Keep the root id 'page_Favorites', the pathStack consumer and this frame (Stack > Column > AppBar, then
// the content): the factory's walker and the navigation host rely on them. A floating button and the kit's
// overlay parts (ConfirmDialog, ContentDialog, BottomSheet, NavDrawer) go last in the Stack.
// Push other screens with this.pathStack.pushPathByName(<name>, <string param>).
// The original has no title bar on Favorites: the AppBar is left out, as on Home; Back pops.
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppColors, Size, Space } from '../theme/Theme';
import { BottomSheet, EmptyState, Icons, Snackbar } from '../kit/Kit';
import { BottomNav } from '../common/BottomNav';
import { InsertEventSheet } from '../common/InsertEventSheet';
import { Day, countdownText, EventFormat, formatName, originalDay, yearsNext, yearsNow } from '../common/EventFormat';
import { Event } from '../model/Event';
import { EventStore } from '../model/EventStore';
import { SettingsStore } from '../model/SettingsStore';
import { StatsCard } from '../components/favorites/StatsCard';
import { GlanceDay, GlanceRow } from '../components/favorites/GlanceRow';
import { FavoriteRowView } from '../components/favorites/FavoriteRowView';
import { generateFullStats, generateRandomStat } from '../components/favorites/StatsGenerator';
import { StatsSheetContent } from '../components/favorites/StatsSheetContent';

/** One favorite, with its texts ready. */
class FavItem {
  key: string = '';
  id: number = 0;
  index: number = 0;
  name: string = '';
  date: string = '';
  years: string = '';
  countdown: string = '';
}

@ComponentV2
export struct FavoritesPage {
  @Consumer('pathStack') pathStack: NavPathStack = new NavPathStack();
  @Local items: FavItem[] = [];
  @Local glance: GlanceDay[] = [];
  @Local statsSubtitle: string = '';
  @Local statsDescription: string = '';
  @Local sheetText: string = '';
  @Local eventCount: number = 0;
  @Local statsShown: boolean = false;
  @Local collapsed: boolean = false;
  @Local sheetShown: boolean = false;
  @Local snackMessage: string = '';
  private snackTimer: number = -1;
  private store: EventStore = EventStore.getInstance();

  aboutToAppear(): void {
    this.collapsed = this.store.isCardCollapsed();
    this.reload();
  }

  aboutToDisappear(): void {
    clearTimeout(this.snackTimer);
  }

  private showSnack(message: string): void {
    clearTimeout(this.snackTimer);
    this.snackMessage = message;
    this.snackTimer = setTimeout(() => {
      this.snackMessage = '';
    }, 6000);
  }

  private async reload(): Promise<void> {
    try {
      const all = await this.store.list();
      const favorites = await this.store.favorites();
      this.fillStats(all);
      this.glance = this.buildGlance(all);
      this.items = this.buildItems(favorites);
    } catch (e) {
      hilog.error(0x0001, 'Favorites', 'load failed: %{public}s', JSON.stringify(e));
      this.showSnack(EventFormat.str('load_failed'));
    }
  }

  private buildItems(events: Event[]): FavItem[] {
    return events.map((e: Event, i: number) => {
      const item = new FavItem();
      const original = originalDay(e);
      item.id = e.id;
      item.index = i;
      item.name = formatName(e);
      item.date = e.yearMatter ? EventFormat.fullDate(EventStore.nextOf(e)) : EventFormat.monthDay(EventStore.nextOf(e));
      if (e.yearMatter) {
        item.years = e.type === 'BIRTHDAY' ?
          EventFormat.str('years_born_line', `${yearsNow(original)}`, `${yearsNext(original)}`, original.year) :
          EventFormat.str('years_next_line', `${yearsNow(original)}`, `${yearsNext(original)}`);
      }
      item.countdown = countdownText(e);
      item.key = `${i}_${e.id}_${item.name}_${item.date}_${item.years}_${item.countdown}`;
      return item;
    });
  }

  /** The next ten days from today, those on which an event's next occurrence falls marked. */
  private buildGlance(events: Event[]): GlanceDay[] {
    const today = Day.today();
    const busy = new Set<number>();
    events.forEach((e: Event) => {
      busy.add(EventStore.nextOf(e).epochDay());
    });
    const out: GlanceDay[] = [];
    for (let i = 0; i < 10; i++) {
      const day = today.plusDays(i);
      const g = new GlanceDay();
      g.label = `${day.day}`;
      g.marked = busy.has(day.epochDay());
      out.push(g);
    }
    return out;
  }

  /** The card and the sheet: a random stat and the count; under five birthdays with a year, only what is missing. */
  private fillStats(all: Event[]): void {
    this.eventCount = all.length;
    const enough = all.filter((e: Event) => e.type === 'BIRTHDAY' && e.yearMatter).length >= 5;
    if (!enough) {
      this.statsSubtitle = EventFormat.str('no_stats');
      this.statsDescription = EventFormat.str('no_stats_description');
      this.sheetText = EventFormat.str('no_stats_description');
      return;
    }
    const astrologyDisabled = SettingsStore.getInstance().getFlag('disable_astrology');
    const random = generateRandomStat(all, astrologyDisabled);
    this.statsSubtitle = random.trim() === '' ? EventFormat.str('no_stats') : random;
    this.statsDescription = EventFormat.str('events_counter', all.length);
    this.sheetText = generateFullStats(all, astrologyDisabled).join('\n\n');
  }

  private async toggleCards(): Promise<void> {
    this.collapsed = !this.collapsed;
    try {
      await this.store.setCardCollapsed(this.collapsed);
    } catch (e) {
      hilog.error(0x0001, 'Favorites', 'collapse not saved: %{public}s', JSON.stringify(e));
      this.showSnack(EventFormat.str('save_failed'));
    }
  }

  @Builder
  cardToggle() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.collapsed ? Icons.chevronDown : Icons.chevronUp)
        .fontSize(Size.icon)
        .fontColor([AppColors.onBrand])
    }
    .id('card_toggle')
    .width(Size.tap)
    .height(Size.tap)
    .backgroundColor(AppColors.brand)
    .border({ width: 4, color: AppColors.background })
    .accessibilityText($r('app.string.hide_cards'))
    .onClick(() => {
      this.toggleCards();
    })
  }

  @Builder
  favoriteList() {
    List() {
      Repeat<FavItem>(this.items)
        .each((ri: RepeatItem<FavItem>) => {
          ListItem() {
            FavoriteRowView({
              index: ri.item.index,
              name: ri.item.name,
              date: ri.item.date,
              years: ri.item.years,
              countdown: ri.item.countdown,
              onOpen: () => {
                this.pathStack.pushPathByName('Details', `${ri.item.id}`);
              }
            })
          }
        })
        .key((item: FavItem) => item.key)
        .virtualScroll()
    }
    .id('favorite_list')
    .width('100%')
    .layoutWeight(1)
    .padding({ top: Space.s, bottom: Space.l })
  }

  @Builder
  statsContent() {
    StatsSheetContent({ text: this.sheetText, count: this.eventCount })
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          Stack({ alignContent: Alignment.Top }) {
            Column({ space: Space.s }) {
              if (!this.collapsed) {
                StatsCard({
                  title: EventFormat.str('stats'),
                  subtitle: this.statsSubtitle,
                  description: this.statsDescription,
                  onTap: () => {
                    this.statsShown = true;
                  }
                })
              }
              GlanceRow({
                days: this.glance,
                onTap: () => {
                  this.pathStack.pushPathByName('Overview', '');
                }
              })
            }
            .margin({ top: Size.tap / 2 })
            this.cardToggle()
          }
          .width('100%')
          .padding({ left: Space.l, right: Space.l, top: Space.s })

          if (this.items.length === 0) {
            EmptyState({ symbol: Icons.starFilled, title: $r('app.string.no_favorites'), eid: 'no_favorites' })
          } else {
            this.favoriteList()
          }
          BottomNav({
            current: 'favorites',
            onHome: () => {
              this.pathStack.pop();
            },
            onFavorites: () => {
            },
            onSettings: () => {
              this.pathStack.replacePathByName('Settings', '');
            },
            onAdd: () => {
              this.sheetShown = true;
            }
          })
        }
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])

        if (this.snackMessage !== '') {
          Snackbar({
            message: this.snackMessage,
            actionLabel: '',
            eid: 'snackbar',
            messageId: 'snackbar_text',
            actionId: 'snackbar_action',
            onAction: () => {
              this.snackMessage = '';
            }
          })
        }
        BottomSheet({
          shown: this.statsShown,
          title: $r('app.string.stats'),
          eid: 'stats_sheet',
          onClose: () => {
            this.statsShown = false;
          },
          content: () => {
            this.statsContent();
          }
        })
        InsertEventSheet({
          shown: this.sheetShown,
          editing: null,
          onClose: () => {
            this.sheetShown = false;
          },
          onSaved: (ev: Event) => {
            this.sheetShown = false;
            this.reload();
          }
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(AppColors.background)
    }
    .hideTitleBar(true)
    .id('page_Favorites')
    .onShown(() => {
      this.reload();
    })
  }
}
