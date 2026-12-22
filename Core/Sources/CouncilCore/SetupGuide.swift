import Foundation

/// How to get an API key from each company. Checked against their own help pages on December 22, 2026.
struct GuideStep: Equatable, Sendable {
    var title: String
    var text: String
    var linkName: String?
    var link: URL?

    init(_ title: String, _ text: String, _ linkName: String? = nil, _ link: String? = nil) {
        (self.title, self.text, self.linkName, self.link) = (title, text, linkName, link.flatMap(URL.init(string:)))
    }
}

extension ProviderID {
    /// Everything up to pasting the key, which is the same for all four.
    var setupSteps: [GuideStep] {
        switch self {
        case .claude: [
            GuideStep("Make an account", "Sign in to the Claude Console, or create an account. This is Anthropic's site for API keys. It is separate from the Claude app.",
                      "Open the Claude Console", "https://platform.claude.com"),
            GuideStep("Add credit", "Buy credit on the Billing page. The smallest amount is $5. Leave automatic reload off if you only want to spend what you put in.",
                      "Open Billing", "https://platform.claude.com/spending/billing"),
            GuideStep("Set a spending limit", "Next to Monthly spend limit, tap Set limit or Adjust limit and enter an amount you are happy with. Requests stop when you reach it.",
                      "Open Spend limits", "https://platform.claude.com/spending/spend-limits"),
            GuideStep("Create the key", "Tap Create key. If it first offers other ways to connect, choose Somewhere else. Name it Sidebar. For Scope, pick one workspace, not Organization, or Sidebar cannot use the key. Note when it expires.",
                      "Open API keys", "https://platform.claude.com/keys/api-keys"),
        ]
        case .chatGPT: [
            GuideStep("Make an account", "Sign in to the OpenAI Platform, or create an account. You need a mobile number to verify your first key. A ChatGPT subscription does not pay for API use.",
                      "Open the OpenAI Platform", "https://platform.openai.com"),
            GuideStep("Add credit", "Add your payment details and buy credit. The smallest amount is $5. Auto-reload starts switched on, so turn it off if you only want to spend what you put in.",
                      "Open Billing", "https://platform.openai.com/settings/organization/billing/overview"),
            GuideStep("Set a spending limit", "Under Spend, tap Edit spend limit, enter an amount, turn on Enforce a hard limit, and save. Without the hard limit you only get an alert.",
                      "Open Limits", "https://platform.openai.com/settings/organization/limits"),
            GuideStep("Create the key", "Create a new secret key and name it Sidebar. If it asks what the key may do, allow it to list models and use chat.",
                      "Open API keys", "https://platform.openai.com/api-keys"),
        ]
        case .gemini: [
            GuideStep("Open Google AI Studio", "Sign in with your Google account and accept the terms if you agree with them. Google usually makes a first project and key for you.",
                      "Open Google AI Studio", "https://aistudio.google.com"),
            GuideStep("Choose free or paid", "You can start free, without a card. On the free plan Google may use your questions to improve its products, and people may read them. On the paid plan it does not use them that way. To pay, tap Set up billing next to your project. The smallest amount is usually $5.",
                      "Open Projects", "https://aistudio.google.com/projects"),
            GuideStep("Set a spending limit", "Only needed on the paid plan. Under Monthly spend cap, tap Edit spend cap and enter an amount.",
                      "Open Spend", "https://aistudio.google.com/spend"),
            GuideStep("Get the key", "Copy the key that is already there, or tap Create API key.",
                      "Open API keys", "https://aistudio.google.com/apikey"),
        ]
        case .grok: [
            GuideStep("Make an account", "Sign in to the xAI Console, or create an account. If you use Grok, the same sign-in works, but a Grok subscription does not pay for API use.",
                      "Open the xAI Console", "https://console.x.ai"),
            GuideStep("Add credit", "Buy prepaid credit on the Billing page.",
                      "Open Billing", "https://console.x.ai/team/default/billing"),
            GuideStep("Check your spending limit", "Leave auto top-up off to spend only what you put in. The limit for monthly invoices starts at $0, so requests stop when your credit runs out.",
                      "Open Usage", "https://console.x.ai/team/default/usage"),
            GuideStep("Create the key", "Create a key and name it Sidebar. If it asks what the key may do, allow it to list models and use chat.",
                      "Open API keys", "https://console.x.ai/team/default/api-keys"),
        ]
        }
    }
}
