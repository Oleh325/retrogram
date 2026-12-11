#import <UIKit/UIKit.h>

// Polls and quizzes (1.9.0): the API's message `poll` (the server's
// pollData: question, description, kind, options [{ i, text, votes,
// percent, chosen, correct }], total, quiz, multiple, anonymous, closed,
// voted, results, canVote, canRetract, canVoters, canAdd, explanation,
// closeDate, restriction).

// The poll in a message bubble: options to tap (a tap votes; with several
// answers it ticks, then "Vote"), or the results with bars. Its footer
// says how many voted, or opens who voted.
@interface RGPollView : UIView
// Its height at this width (measured with CoreText: safe off the main thread).
+ (CGFloat)heightFor:(NSDictionary *)poll width:(CGFloat)width;
- (void)showPoll:(NSDictionary *)poll message:(long long)messageId out:(BOOL)out;
// "vote" (options: the indexes), "results" (who voted) or "add" (an option).
@property (nonatomic, copy) void (^onAction)(NSString *action, NSArray *options);
// A tap that lands on something of its own (an option, the footer).
- (BOOL)takesTapAt:(CGPoint)point;
// A vote is shown faded until the poll changes; this ends it (it failed).
+ (void)voteFailed:(long long)messageId;
@end

// Who voted (non-anonymous polls), an option per section.
@interface RGPollVotersViewController : UITableViewController
- (id)initWithChat:(long long)chatId message:(long long)messageId poll:(NSDictionary *)poll;
@end

// Making a poll or quiz: question, description, options and the settings.
@interface RGPollComposeViewController : UITableViewController
- (id)initWithChannel:(BOOL)channel;
// The fields to POST to /api/v1/chat/:id/poll (options as a JSON array).
@property (nonatomic, copy) void (^onSend)(NSDictionary *fields);
@end
