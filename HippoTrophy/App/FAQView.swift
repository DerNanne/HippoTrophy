import SwiftUI

/// One question and its answer. The answer is written as if someone had asked
/// out loud, so it names the button they are looking for rather than describing
/// the feature in the abstract.
private struct FAQEntry: Identifiable {
    let question: String
    let answer: String

    var id: String { question }
}

private struct FAQTopic: Identifiable {
    let title: String
    let entries: [FAQEntry]

    var id: String { title }
}

/// Most of what this app can do sits behind a gesture or a small icon, which is
/// exactly the kind of thing nobody finds by looking. The FAQ is the one place
/// that says out loud where those things are.
struct FAQView: View {
    var body: some View {
        List {
            ForEach(Self.topics) { topic in
                Section(topic.title) {
                    ForEach(topic.entries) { entry in
                        DisclosureGroup {
                            Text(entry.answer)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        } label: {
                            Text(entry.question)
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
        }
        .navigationTitle("FAQ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let topics: [FAQTopic] = [
        FAQTopic(
            title: "Workouts",
            entries: [
                FAQEntry(
                    question: "Can I change the editor's settings for one workout?",
                    answer: "Yes. While training, Editor Settings is in the … menu at the top of the workout; otherwise it is the slider icon. What you change there holds for that workout only. Settings → Workout Editor stays what every workout starts with."
                ),
                FAQEntry(
                    question: "What does Guide Through Workout do?",
                    answer: "It highlights the set to do next. Next on the keyboard goes from weight to reps and then ticks the set off, and when the rest is over the next set is ready to type into. A set counts once it is ticked off. Turn it off in Settings → Workout Editor, or in Editor Settings for one workout."
                ),
                FAQEntry(
                    question: "Why does the rest count up after the last set of an exercise?",
                    answer: "Moving to the next machine takes its own time, so Next Up shows how long your last set is ago instead of what is left. The bar fills up to the rest of the exercise you finished; then you are told once, and it goes on until you tap Ready or tick off the next set. In a superset this comes after its last round."
                ),
                FAQEntry(
                    question: "Can I train without the rest timer?",
                    answer: "Yes. Turn off Rest Timer in Settings → Workout Editor, or in Editor Settings for one workout. Then no rest is timed and the editor shows nothing of them. The rests you set for single exercises are kept for when you turn it on again."
                ),
                FAQEntry(
                    question: "How do I time my cardio or a hold?",
                    answer: "Tap Start under the fields of a cardio or isometric exercise in a running workout, on your iPhone or your watch. The clock counts up beside the duration you planned, and you can pause it. Done ticks the set off and fills in the time you trained. Train one side at a time and the clock runs once for each; with Unilateral, Same Weight the second side counts towards the time of the first, and the set keeps the shorter of the two. If your watch measures your heart rate, the average of that time goes into the Heart Rate field; correct the duration later and the average follows. Cancel leaves everything as it was. Left running long past your plan, the app asks whether you are still going. You never have to use the clock: ticking the set off works as always. An exercise of your own takes part once it is filed under Cardio or Isometrics and has a Duration or a Heart Rate field. To hide Start, turn off Time Cardio and Isometrics under Settings → Workout Editor."
                ),
                FAQEntry(
                    question: "How do I train in intervals?",
                    answer: "Add one of the interval exercises, like Exercise Bike Intervals, to a workout or a template. Edit Plan sets the intervals of a round, how often it repeats, and a warm-up and cool-down if you want them. Give an interval a target heart rate, and you see it while you train and beside what your watch measured; without a watch, you type your heart rate in afterwards. Start Intervals then leads you through: the time counts down, and a sound and a vibration tell you when the next one begins. A rising sound means harder, a falling one easier. It works with the screen locked if the app may send notifications, and it follows your ring switch. While you wear your watch and your iPhone is locked, the signal comes on your wrist. Skip goes on to the next interval, and Stop ends the training and keeps what you did; Go On continues with the next interval. An exercise of your own works the same once it logs sets with a number field Round, a text field Intensity and a duration; a number field Target HR adds the target heart rate."
                ),
                FAQEntry(
                    question: "How do I see my heart rate while I train?",
                    answer: "With an Apple Watch, turn on Heart Rate under Settings → Apple Watch. The watch then measures while you train and shows your heart rate beside the set; your iPhone shows it under the workout's clock while the app is open. Average, highest and the curve stay with the workout. The watch measures for one app at a time, so there is no need to start a workout in Apple's app as well."
                ),
                FAQEntry(
                    question: "How do I bring in workouts from Apple Health?",
                    answer: "Settings → Apple Health → Import Workouts lists the workouts recorded with your watch or other apps that are not here yet. Pick the ones you want, or narrow the list to one kind and tap Select All. Each row says what becomes of it. Rides, walks, runs and yoga become a workout with one exercise. A recording made while you logged a workout here goes to that workout: it gets the heart rate and calories, and the time if it had none; your exercises, sets and notes stay. Where only the day matches, a yellow sign asks you to look. The … button sends a recording somewhere else. Strength training you did not log here comes in without exercises, since Apple Health does not know them. Everything is copied once: a later change in Apple Health does not arrive here, and nothing there is changed. Delete an imported workout here, and the list offers it again."
                ),
                FAQEntry(
                    question: "What do the two calorie numbers mean?",
                    answer: "Active is what the training took, in total adds what your body uses at rest in the same time. Both are Apple's estimates, from your heart rate and the body data in Apple Health. Without permission to read resting energy there is only the active number. To hide calories, turn off Show Calories under Settings → Apple Health."
                ),
                FAQEntry(
                    question: "Can I change a template for just one day, or plan my week?",
                    answer: "Yes. Plan Workout in the template's menu asks for the day and opens a copy to change; the template stays as it is. Planned workouts stand first in the row, by their day, and once you have trained one it is gone. To move one to another day, tap Edit in its menu, then Day. Any Day turns it into a template that stays. One you do not train goes to Recently Deleted a week after its day."
                ),
                FAQEntry(
                    question: "How do I get a deleted template back?",
                    answer: "Tap the trash can next to Templates on the start screen, then Restore in the template's menu. Deleted templates stay there for \(Trash.days) days; each one says how many are left. The trash can is only there while it holds something. Workouts you started from a template are never deleted with it."
                ),
                FAQEntry(
                    question: "How do I repeat a workout I already did?",
                    answer: "Press and hold the workout in the History list and pick Copy Workout. You get a copy dated today, with the same exercises and sets as a starting point, opened for editing right away."
                ),
                FAQEntry(
                    question: "What happens to my history when I switch the weight unit?",
                    answer: "It shows in the new unit, and nothing is lost. Sets are always stored in kilograms, so a set logged as 135 lb reads \(WeightUnit.kilograms.formatted(kilograms: WeightUnit.pounds.kilograms(from: 135))) after switching to kilograms, and 135 lb again when you switch back."
                ),
                FAQEntry(
                    question: "How do I delete a workout?",
                    answer: "Swipe left on it in the History list."
                )
            ]
        ),
        FAQTopic(
            title: "Exercises",
            entries: [
                FAQEntry(
                    question: "How do I delete an exercise?",
                    answer: "Press and hold the exercise card in the workout editor and pick Delete Exercise. Its sets are deleted with it. A plain tap only collapses or expands the exercise, so you cannot lose one by tapping."
                ),
                FAQEntry(
                    question: "The exercise I want is not in the list.",
                    answer: "Your exercise list is the Exercises tab. Add the name there, or use Import to bring in a prepared list. Everything in that list shows up when you add an exercise to a workout."
                ),
                FAQEntry(
                    question: "Can I keep only the exercise I am working on open?",
                    answer: "Yes — turn on Collapse Other Exercises in Settings → Workout Editor. Expanding one exercise then folds the others away."
                ),
                FAQEntry(
                    question: "Where do I note something about an exercise?",
                    answer: "The note icon in the exercise header. A filled icon means a note is already there."
                ),
                FAQEntry(
                    question: "What did I lift for this exercise last time?",
                    answer: "An open exercise shows the last time you logged it in a line under its name, for example 3 days ago: 60 kg × 8, 8, 8. Tapping that line, or the chart icon in the exercise header, opens every earlier entry for that exercise. The same history is available per exercise in the Exercises tab. If you would rather have the room, turn Show Last Performance off in Settings → Workout Editor."
                ),
                FAQEntry(
                    question: "How do I see my progress on an exercise?",
                    answer: "Open the exercise history with the chart icon. Above the list, a graph shows one point per workout; touch it to see a workout's number and the set it comes from. The menu above the graph switches between Est. 1RM, Max Weight, Volume and Most Reps, and the choice is kept for every exercise. The graph reads the Weight and Reps fields, so an exercise needs both to have one. Sides logged as L/R get a line each."
                ),
                FAQEntry(
                    question: "What is the Est. 1RM?",
                    answer: "An estimate of the most you could lift for a single rep, worked out from the best set of each workout: weight × (1 + reps ÷ 30). Warm-up sets do not pull it down, and more reps at the same weight count as progress just like more weight. Past about twelve reps the estimate gets rough, but the trend stays readable."
                )
            ]
        ),
        FAQTopic(
            title: "Sets",
            entries: [
                FAQEntry(
                    question: "How do I delete a single set?",
                    answer: "The minus button in the set row. That deletes only that set — the exercise stays."
                ),
                FAQEntry(
                    question: "How do I log the same set again?",
                    answer: "The copy icon in the set row adds another set with the same weight and reps, ready to adjust."
                ),
                FAQEntry(
                    question: "How do I change the order of the sets?",
                    answer: "Drag a set by the handle on the right of its row."
                ),
                FAQEntry(
                    question: "What are the three bars at the end of a set?",
                    answer: "How hard the set felt — one bar for easy, two for normal, three for hard. Tap them to pick another level; it is saved with the set and shows up again in the exercise history. If you would rather count the reps you had left, set Rate Effort to Reps in Reserve in Settings → Workout Editor, where 0 means failure; Off rates nothing. That holds for exercises you add from then on, and those already logged keep the way they were rated."
                )
            ]
        ),
        FAQTopic(
            title: "Bilateral and Unilateral",
            entries: [
                FAQEntry(
                    question: "How do I log an exercise one side at a time?",
                    answer: "Every exercise is bilateral, both sides at once, or unilateral, one side at a time. A unilateral one — Bulgarian Split Squat, or the catalog's forms named with (Unilateral), like Leg Press (Unilateral) — has a badge next to its name; tap it to pick one of its two modes. For an exercise of your own, choose in the Exercises tab: Sides."
                ),
                FAQEntry(
                    question: "What is the difference between the two unilateral modes?",
                    answer: "Unilateral, Same Weight keeps a single list of sets and means the weight counts per side. Unilateral, Log L/R gives you a Left and Right switcher above the sets and logs the two sides apart, for when they differ — or when you train only one side for a while; fill in that side and leave the other empty."
                ),
                FAQEntry(
                    question: "Why does a Same Weight set take two ticks?",
                    answer: "One row stands for both sides, so you tick it once per side: the first tap fills half the circle and starts a short purple Switch Sides rest, the second finishes the set and starts the normal rest. Logged L/R, the same rest follows the first side of a set, when its other side is next. Until then the set counts as not done. A half tick is kept while the app is open. Rest Between Sides in Settings → Workout Editor sets the length, or turns it off."
                ),
                FAQEntry(
                    question: "Can I see left and right together?",
                    answer: "Yes. Show Left and Right in Settings → Workout Editor, or in Editor Settings for one workout, shows an L/R exercise as one list instead of tabs, with an Add button per side. It goes from side to side from the side it starts with, and a side with more sets runs on alone. Drag a set in the list and the order is yours: any order you like, kept in the workout. Tabs keep it but cannot change it."
                ),
                FAQEntry(
                    question: "How do I say which side comes first?",
                    answer: "Starts with, above the sets of a unilateral exercise. A template's own choice comes first; otherwise it proposes the side you started with last time, or Left if there is none. What you pick holds for this workout and is proposed next time. In a template, leave it on Last Time or prescribe a side. The workout's page says which side came first."
                ),
                FAQEntry(
                    question: "Can I switch a mode back?",
                    answer: "Yes, and nothing is deleted — the sets move along. Leaving the L/R log merges left and right into one list, so it asks first when both sides actually hold sets."
                ),
                FAQEntry(
                    question: "How do I compare my two sides?",
                    answer: "Log the exercise L/R: its history and its progress graph show Left and Right apart. A history from before the split into bilateral and unilateral that holds both kinds of entry also gets a Per Side button, which adds the per-side weight in brackets to the bilateral rows."
                )
            ]
        ),
        FAQTopic(
            title: "Fields and Sets",
            entries: [
                FAQEntry(
                    question: "Can an exercise log something other than weight and reps?",
                    answer: "Yes. A set is a row of the exercise's fields. Weight & Reps keeps those two and takes more beside them; Custom is only the fields you pick. Up to six in all — a distance, a duration, a note. Custom also asks whether it has sets: No sets is one entry rather than a list of sets, like a rowing session."
                ),
                FAQEntry(
                    question: "How do I change the fields of an exercise?",
                    answer: "In the Exercises tab, tap the exercise to open its editor: add fields of your own, take them out, or pick Custom to choose all of them. Workouts you already logged get a new field empty and keep everything else."
                ),
                FAQEntry(
                    question: "What happens when I switch an exercise I have logged with several sets to No sets?",
                    answer: "Every set becomes an entry of its own in that workout, in the same order — nothing is lost. Switching back changes nothing."
                ),
                FAQEntry(
                    question: "Can I log the same exercise twice in one workout?",
                    answer: "Yes — add it to the workout a second time and you get a second entry."
                ),
                FAQEntry(
                    question: "What is a superset?",
                    answer: "Two exercises trained by alternating between them — a set of one, then a set of the other, back and forth — rather than finishing one before starting the next. Add Exercise, then Superset, to pick both at once; or long-press an exercise already in the workout and Convert to Superset to pair it with one that is already there. The sets are listed in the order you did them, the lower exercise tinted; drag a set to change that order, and use Add A or Add B for the next one. Each keeps its own mode and history. Left/Right logging is not available inside a superset."
                )
            ]
        ),
        FAQTopic(
            title: "Your List and Your Data",
            entries: [
                FAQEntry(
                    question: "How do I rename or remove an exercise from my list?",
                    answer: "In the Exercises tab, tap an exercise to rename it or change what it logs, swipe left to remove it. A rename follows the exercise through your history; removing one leaves what you logged in place."
                ),
                FAQEntry(
                    question: "I have the same exercise twice under different names. Can I join them?",
                    answer: "The Exercises tab, then Merge Two Exercises. Pick which one goes and which one stays, say which of its fields mean the same, and everything logged with the first moves to the second."
                ),
                FAQEntry(
                    question: "How do I back up my data?",
                    answer: "Backup on the main screen, then Export Backup. Everything you leave switched on lands in one file — you can leave parts out to share just your exercise list, for example. With photos, that file is a ZIP."
                ),
                FAQEntry(
                    question: "How do I import a backup?",
                    answer: "Backup on the main screen, then Import Backup, and pick the exported file, the JSON or the ZIP. You choose what to bring in and whether the workouts are added to what is already there or replace all of it. Where the file and your list disagree about an exercise, you are asked before anything is written."
                )
            ]
        ),
        FAQTopic(
            title: "Your Own Server",
            entries: [
                FAQEntry(
                    question: "How do I keep two iPhones the same?",
                    answer: "With a HippoTrophy server of your own. Connect each iPhone to it under Settings → Server with the same user name, and what you do on one is on the other the next time it syncs: when you open or leave the app, when you finish a workout, and when you pull down the list on a tab. The server shows the same data in the browser, where you can change it too. Nothing goes anywhere else, and with no server and no WebDAV Backup connected the app never uses the network."
                ),
                FAQEntry(
                    question: "How do I get such a server?",
                    answer: "You run it yourself, in Docker, on a computer at home or one you rent. It comes with HippoTrophy's source code, which you find under Settings → About; the folder web says how to start it and how to make a user. The app reaches it over HTTPS only."
                ),
                FAQEntry(
                    question: "What if I change the same thing on two devices?",
                    answer: "Different workouts, templates and exercises simply come together. Where both changed the same one, the later change stands, and the app says so. Show Details in that notice lists what came from other devices, and you can take any of it back."
                ),
                FAQEntry(
                    question: "What does WebDAV Backup do?",
                    answer: "It keeps a backup of everything on a WebDAV server of your own: when you finish a workout, when you leave the app after changing something, and when you pull down the list on a tab, never while a workout is running. The server holds backup.zip, the newest, and a copy for each of the last 14 days in history/. It is a backup and goes one way, so only one iPhone writes to it. Another one finds a backup it did not write and asks whether to import or to replace it. Backup → Import from WebDAV on the main screen brings it in at any time. You can use it beside a HippoTrophy server."
                ),
                FAQEntry(
                    question: "Which server can I use for WebDAV Backup?",
                    answer: "Any WebDAV server reached over HTTPS. With Nextcloud, the address is https://your-cloud/remote.php/dav/files/your-user-name/, and instead of your password you make an app password under Personal Settings → Security. A small WebDAV server in Docker works too. The app makes a folder called HippoTrophy at the address and writes only there."
                ),
                FAQEntry(
                    question: "My server has a certificate I made myself. How does the iPhone trust it?",
                    answer: "Send the certificate of your own certificate authority to the iPhone — the .pem or .crt file, by AirDrop or mail — and install it under Settings → General → VPN & Device Management. Then turn it on under Settings → General → About → Certificate Trust Settings. The app has no way around this on purpose: a certificate the iPhone does not trust is exactly what someone in the middle would show."
                )
            ]
        )
    ]
}

#Preview {
    NavigationStack {
        FAQView()
    }
}
